\set ON_ERROR_STOP on
TRUNCATE log_reserva, reserva, sala_recurso, recurso, sala, usuario RESTART IDENTITY CASCADE;

INSERT INTO usuario(nome, email, perfil)
SELECT 'Usuario '||g, 'user'||g||'@inst.edu.br', (ARRAY['ALUNO','PROFESSOR','SERVIDOR'])[1 + g % 3]
FROM generate_series(1, 200) g;

INSERT INTO sala(nome, tipo, capacidade)
SELECT CASE WHEN g <= 20 THEN 'Sala '||g ELSE 'Lab '||(g-20) END,
       CASE WHEN g <= 20 THEN 'SALA' ELSE 'LABORATORIO' END,
       10 + floor(random()*50)::int
FROM generate_series(1, 30) g;

INSERT INTO recurso(nome) VALUES ('Projetor'), ('Computadores'), ('Quadro branco'), ('Ar-condicionado');

INSERT INTO sala_recurso(sala_id, recurso_id, quantidade)
SELECT s.id, r.id, CASE WHEN r.nome = 'Computadores' THEN s.capacidade ELSE 1 END
FROM sala s CROSS JOIN recurso r
WHERE random() < 0.6 OR (s.tipo = 'LABORATORIO' AND r.nome = 'Computadores');

INSERT INTO reserva(usuario_id, sala_id, periodo, participantes, status)
SELECT 1 + floor(random()*200)::int,
       s.id,
       tstzrange(t.ini, t.ini + interval '1 hour', '[)'),
       1 + floor(random()*s.capacidade)::int,
       (CASE WHEN random() < 0.15 THEN 'CANCELADA' ELSE 'ATIVA' END)::status_reserva
FROM sala s
CROSS JOIN generate_series(0, 100) AS d
CROSS JOIN generate_series(8, 17)  AS h
CROSS JOIN LATERAL (SELECT ((date '2026-08-01' + d)::timestamp + make_interval(hours => h))
                           AT TIME ZONE 'America/Fortaleza' AS ini) t
WHERE random() < 0.4;

REFRESH MATERIALIZED VIEW mv_ocupacao_mensal;
ANALYZE;

SELECT (SELECT count(*) FROM usuario)     AS usuarios,
       (SELECT count(*) FROM sala)        AS salas,
       (SELECT count(*) FROM reserva)     AS reservas,
       (SELECT count(*) FROM log_reserva) AS linhas_de_log;
