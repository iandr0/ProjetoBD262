DROP INDEX IF EXISTS idx_reserva_usuario_ativa;
DROP INDEX IF EXISTS idx_reserva_sala_dia;
ANALYZE reserva;

\echo '=== ANTES (sem indice 1) ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT reserva_id, sala, inicio, fim FROM v_reservas_usuario
WHERE usuario_id = 42 AND status = 'ATIVA' AND inicio > timestamp '2026-09-01' ORDER BY inicio;

CREATE INDEX idx_reserva_usuario_ativa ON reserva (usuario_id, lower(periodo)) WHERE status = 'ATIVA';
ANALYZE reserva;

\echo '=== DEPOIS (com indice 1) ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT reserva_id, sala, inicio, fim FROM v_reservas_usuario
WHERE usuario_id = 42 AND status = 'ATIVA' AND inicio > timestamp '2026-09-01' ORDER BY inicio;

\echo '=== ANTES (sem indice 2) ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT inicio, fim, responsavel FROM v_agenda_dia WHERE sala_id = 7 AND dia = date '2026-10-05' ORDER BY inicio;

CREATE INDEX idx_reserva_sala_dia ON reserva
  (sala_id, ((lower(periodo) AT TIME ZONE 'America/Fortaleza')::date)) WHERE status = 'ATIVA';
ANALYZE reserva;

\echo '=== DEPOIS (com indice 2) ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT inicio, fim, responsavel FROM v_agenda_dia WHERE sala_id = 7 AND dia = date '2026-10-05' ORDER BY inicio;

