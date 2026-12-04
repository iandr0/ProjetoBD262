\set ON_ERROR_STOP on
SET client_min_messages = warning;

CREATE EXTENSION IF NOT EXISTS btree_gist; 

DROP MATERIALIZED VIEW IF EXISTS mv_ocupacao_mensal;
DROP VIEW  IF EXISTS v_agenda_dia, v_reservas_usuario;
DROP TABLE IF EXISTS log_reserva, reserva, sala_recurso, recurso, sala, usuario CASCADE;
DROP FUNCTION IF EXISTS criar_reserva(int,int,timestamptz,timestamptz,int);
DROP FUNCTION IF EXISTS cancelar_reserva(bigint,int);
DROP FUNCTION IF EXISTS taxa_ocupacao(int,date);
DROP FUNCTION IF EXISTS atualizar_ocupacao();
DROP FUNCTION IF EXISTS trg_audit_reserva();
DROP FUNCTION IF EXISTS trg_regras_reserva();
DROP TYPE   IF EXISTS status_reserva;
DROP DOMAIN IF EXISTS email_dom;

CREATE TYPE   status_reserva AS ENUM ('ATIVA', 'CANCELADA');
CREATE DOMAIN email_dom AS text CHECK (VALUE ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$');

CREATE TABLE usuario (
  id     serial    PRIMARY KEY,
  nome   text      NOT NULL,
  email  email_dom NOT NULL UNIQUE,
  perfil text      NOT NULL CHECK (perfil IN ('ALUNO','PROFESSOR','SERVIDOR'))
);

CREATE TABLE sala (
  id         serial PRIMARY KEY,
  nome       text   NOT NULL UNIQUE,
  tipo       text   NOT NULL CHECK (tipo IN ('SALA','LABORATORIO')),
  capacidade int    NOT NULL CHECK (capacidade > 0)
);

CREATE TABLE recurso (
  id   serial PRIMARY KEY,
  nome text   NOT NULL UNIQUE
);

CREATE TABLE sala_recurso (
  sala_id    int NOT NULL REFERENCES sala(id)    ON DELETE CASCADE, 
  recurso_id int NOT NULL REFERENCES recurso(id) ON DELETE RESTRICT,
  quantidade int NOT NULL DEFAULT 1 CHECK (quantidade > 0),
  PRIMARY KEY (sala_id, recurso_id)
);

CREATE TABLE reserva (
  id            bigserial      PRIMARY KEY,
  usuario_id    int            NOT NULL REFERENCES usuario(id) ON DELETE RESTRICT,
  sala_id       int            NOT NULL REFERENCES sala(id)    ON DELETE RESTRICT,
  periodo       tstzrange      NOT NULL,
  participantes int            NOT NULL CHECK (participantes > 0),
  status        status_reserva NOT NULL DEFAULT 'ATIVA',
  criado_em     timestamptz    NOT NULL DEFAULT now(),
  CONSTRAINT periodo_valido CHECK (
        NOT isempty(periodo)
    AND NOT lower_inf(periodo) AND NOT upper_inf(periodo)
    AND lower_inc(periodo)     AND NOT upper_inc(periodo)),
  CONSTRAINT duracao_max CHECK (upper(periodo) - lower(periodo) <= interval '4 hours'),
  CONSTRAINT sem_conflito EXCLUDE USING gist (sala_id WITH =, periodo WITH &&)
      WHERE (status = 'ATIVA')
);

CREATE TABLE log_reserva (
  id           bigserial   PRIMARY KEY,
  reserva_id   bigint      NOT NULL,   
  operacao     text        NOT NULL,   
  usuario_bd   text        NOT NULL DEFAULT session_user,
  dados_antes  jsonb,
  dados_depois jsonb,
  em           timestamptz NOT NULL DEFAULT now()
);

CREATE FUNCTION trg_audit_reserva() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    INSERT INTO log_reserva(reserva_id, operacao, dados_depois)
    VALUES (NEW.id, 'INSERT', to_jsonb(NEW));
  ELSE
    INSERT INTO log_reserva(reserva_id, operacao, dados_antes, dados_depois)
    VALUES (NEW.id,
            CASE WHEN OLD.status = 'ATIVA' AND NEW.status = 'CANCELADA'
                 THEN 'CANCELAMENTO' ELSE 'UPDATE' END,
            to_jsonb(OLD), to_jsonb(NEW));
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER audit_reserva AFTER INSERT OR UPDATE ON reserva
FOR EACH ROW EXECUTE FUNCTION trg_audit_reserva();

CREATE FUNCTION trg_regras_reserva() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE v_cap int; v_qtd int;
BEGIN
  IF NEW.status <> 'ATIVA' THEN RETURN NEW; END IF;

  SELECT capacidade INTO v_cap FROM sala WHERE id = NEW.sala_id;
  IF NEW.participantes > v_cap THEN
    RAISE EXCEPTION 'Capacidade excedida: a sala comporta % pessoas e foram informadas %.',
                    v_cap, NEW.participantes;
  END IF;

  IF lower(NEW.periodo) > now() THEN
    PERFORM 1 FROM usuario WHERE id = NEW.usuario_id FOR NO KEY UPDATE;
    SELECT count(*) INTO v_qtd FROM reserva
     WHERE usuario_id = NEW.usuario_id AND status = 'ATIVA'
       AND lower(periodo) > now() AND id IS DISTINCT FROM NEW.id;
    IF v_qtd >= 3 THEN
      RAISE EXCEPTION 'Limite atingido: o usuario ja possui 3 reservas ativas futuras.';
    END IF;
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER regras_reserva BEFORE INSERT OR UPDATE ON reserva
FOR EACH ROW EXECUTE FUNCTION trg_regras_reserva();

CREATE FUNCTION criar_reserva(p_usuario int, p_sala int, p_inicio timestamptz,
                              p_fim timestamptz, p_participantes int)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_id bigint;
BEGIN
  IF p_usuario IS NULL OR p_sala IS NULL OR p_inicio IS NULL OR p_fim IS NULL OR p_participantes IS NULL THEN
    RAISE EXCEPTION 'Todos os campos sao obrigatarios.';
  END IF;
  IF p_fim <= p_inicio THEN
    RAISE EXCEPTION 'Periodo invalido: o fim deve ser posterior ao inrcio.';
  END IF;
  IF p_inicio < now() THEN
    RAISE EXCEPTION 'Nao e possivel reservar no passado.';
  END IF;
  IF p_fim - p_inicio > interval '4 hours' THEN
    RAISE EXCEPTION 'Durao maxima de uma reserva e de 4 horas.';
  END IF;
  IF p_participantes <= 0 THEN
    RAISE EXCEPTION 'O numero de participantes deve ser maior que zero.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM usuario WHERE id = p_usuario) THEN
    RAISE EXCEPTION 'Usuario % nao encontrado.', p_usuario;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM sala WHERE id = p_sala) THEN
    RAISE EXCEPTION 'Sala % nao encontrada.', p_sala;
  END IF;

  INSERT INTO reserva(usuario_id, sala_id, periodo, participantes)
  VALUES (p_usuario, p_sala, tstzrange(p_inicio, p_fim, '[)'), p_participantes)
  RETURNING id INTO v_id;
  RETURN v_id;
EXCEPTION
  WHEN exclusion_violation THEN
    RAISE EXCEPTION 'Conflito: a sala ja esta reservada em parte desse horario.';
END $$;

CREATE FUNCTION cancelar_reserva(p_reserva bigint, p_usuario int)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE r reserva%ROWTYPE;
BEGIN
  SELECT * INTO r FROM reserva WHERE id = p_reserva FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Reserva % nao existe.', p_reserva; END IF;
  IF r.usuario_id <> p_usuario THEN RAISE EXCEPTION 'Apenas o dono pode cancelar a reserva.'; END IF;
  IF r.status = 'CANCELADA' THEN RAISE EXCEPTION 'A reserva ja esta cancelada.'; END IF;
  IF lower(r.periodo) <= now() THEN RAISE EXCEPTION 'Nao a possivel cancelar uma reserva ja iniciada.'; END IF;
  UPDATE reserva SET status = 'CANCELADA' WHERE id = p_reserva;
END $$;

CREATE FUNCTION taxa_ocupacao(p_sala int, p_mes date) RETURNS numeric
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_ini timestamptz; v_fim timestamptz; v_dias int; v_horas numeric;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM sala WHERE id = p_sala) THEN
    RAISE EXCEPTION 'Sala % nao encontrada.', p_sala;
  END IF;
  v_ini  := date_trunc('month', p_mes::timestamp) AT TIME ZONE 'America/Fortaleza';
  v_fim  := (date_trunc('month', p_mes::timestamp) + interval '1 month') AT TIME ZONE 'America/Fortaleza';
  v_dias := extract(day FROM (date_trunc('month', p_mes::timestamp) + interval '1 month' - interval '1 day'))::int;

  SELECT coalesce(sum(extract(epoch FROM upper(x) - lower(x))), 0) / 3600 INTO v_horas
  FROM (SELECT r.periodo * tstzrange(v_ini, v_fim) AS x          -- "*" = interseção de ranges
          FROM reserva r
         WHERE r.sala_id = p_sala AND r.status = 'ATIVA'
           AND r.periodo && tstzrange(v_ini, v_fim)) t;

  RETURN round(100 * v_horas / (14 * v_dias), 2);
END $$;

CREATE VIEW v_agenda_dia AS
SELECT s.id AS sala_id, s.nome AS sala,
       (lower(r.periodo) AT TIME ZONE 'America/Fortaleza')::date AS dia,
       lower(r.periodo) AT TIME ZONE 'America/Fortaleza' AS inicio,
       upper(r.periodo) AT TIME ZONE 'America/Fortaleza' AS fim,
       u.nome AS responsavel, r.participantes
FROM reserva r
JOIN sala s    ON s.id = r.sala_id
JOIN usuario u ON u.id = r.usuario_id
WHERE r.status = 'ATIVA';

CREATE VIEW v_reservas_usuario AS
SELECT u.id AS usuario_id, r.id AS reserva_id, s.nome AS sala,
       lower(r.periodo) AT TIME ZONE 'America/Fortaleza' AS inicio,
       upper(r.periodo) AT TIME ZONE 'America/Fortaleza' AS fim,
       r.status
FROM reserva r
JOIN usuario u ON u.id = r.usuario_id
JOIN sala s    ON s.id = r.sala_id;

CREATE MATERIALIZED VIEW mv_ocupacao_mensal AS
SELECT sala_id, sala, mes,
       count(*)                      AS qtd_reservas,
       round(sum(horas), 1)          AS horas_reservadas,
       round(100 * sum(horas) / (14 * extract(day FROM (mes + interval '1 month' - interval '1 day'))), 2)
                                     AS pct_ocupacao
FROM (SELECT s.id AS sala_id, s.nome AS sala,
             date_trunc('month', lower(r.periodo) AT TIME ZONE 'America/Fortaleza')::date AS mes,
             extract(epoch FROM upper(r.periodo) - lower(r.periodo)) / 3600 AS horas
        FROM reserva r JOIN sala s ON s.id = r.sala_id
       WHERE r.status = 'ATIVA') t
GROUP BY sala_id, sala, mes;

CREATE UNIQUE INDEX ux_mv_ocupacao ON mv_ocupacao_mensal (sala_id, mes); 

CREATE FUNCTION atualizar_ocupacao() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  REFRESH MATERIALIZED VIEW CONCURRENTLY mv_ocupacao_mensal;
END $$;

DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'app_reservas') THEN
    CREATE ROLE app_reservas LOGIN PASSWORD 'app123';  
  END IF;
END $$;

REVOKE ALL ON ALL TABLES IN SCHEMA public FROM PUBLIC, app_reservas;
REVOKE EXECUTE ON FUNCTION criar_reserva(int,int,timestamptz,timestamptz,int),
                           cancelar_reserva(bigint,int), taxa_ocupacao(int,date),
                           atualizar_ocupacao(), trg_audit_reserva(), trg_regras_reserva()
  FROM PUBLIC;

GRANT USAGE ON SCHEMA public TO app_reservas;
GRANT SELECT ON v_agenda_dia, v_reservas_usuario, mv_ocupacao_mensal TO app_reservas;
GRANT EXECUTE ON FUNCTION criar_reserva(int,int,timestamptz,timestamptz,int),
                          cancelar_reserva(bigint,int), taxa_ocupacao(int,date),
                          atualizar_ocupacao() TO app_reservas;
