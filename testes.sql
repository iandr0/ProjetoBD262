\set VERBOSITY terse
RESET ROLE;
UPDATE reserva SET status = 'CANCELADA' WHERE usuario_id IN (3,4,5) AND lower(periodo) > now();  -- limpa execuções anteriores
SET ROLE app_reservas;

\echo '--- 1. Reserva valida (deve funcionar) ---'
SELECT criar_reserva(3, 1, date_trunc('hour', now()) + interval '40 days',
                           date_trunc('hour', now()) + interval '40 days 2 hours', 5) AS id1 \gset

\echo '--- 2. Conflito de horario (deve falhar) ---'
SELECT criar_reserva(4, 1, date_trunc('hour', now()) + interval '40 days 1 hour',
                           date_trunc('hour', now()) + interval '40 days 3 hours', 5);

\echo '--- 3. Capacidade excedida (deve falhar) ---'
SELECT criar_reserva(4, 2, date_trunc('hour', now()) + interval '41 days',
                           date_trunc('hour', now()) + interval '41 days 1 hour', 999);

\echo '--- 4. Duracao maior que 4h (deve falhar) ---'
SELECT criar_reserva(4, 2, date_trunc('hour', now()) + interval '41 days',
                           date_trunc('hour', now()) + interval '41 days 5 hours', 5);

\echo '--- 5. Reserva no passado (deve falhar) ---'
SELECT criar_reserva(4, 2, now() - interval '2 days', now() - interval '1 day 23 hours', 5);

\echo '--- 6. Limite de 3 reservas futuras: 3 passam, a quarta falha ---'
SELECT criar_reserva(4, 3, date_trunc('hour', now()) + interval '42 days', date_trunc('hour', now()) + interval '42 days 1 hour', 5);
SELECT criar_reserva(4, 3, date_trunc('hour', now()) + interval '43 days', date_trunc('hour', now()) + interval '43 days 1 hour', 5);
SELECT criar_reserva(4, 3, date_trunc('hour', now()) + interval '44 days', date_trunc('hour', now()) + interval '44 days 1 hour', 5);
SELECT criar_reserva(4, 3, date_trunc('hour', now()) + interval '45 days', date_trunc('hour', now()) + interval '45 days 1 hour', 5);

\echo '--- 7. Cancelar reserva de outro usuario (deve falhar) ---'
SELECT cancelar_reserva(:id1, 5);

\echo '--- 8. Cancelar a prppria reserva (deve funcionar) ---'
SELECT cancelar_reserva(:id1, 3);

\echo '--- 9. Cancelar de novo (deve falhar) ---'
SELECT cancelar_reserva(:id1, 3);

\echo '--- 10. Acesso direto a tabela (deve falhar: permission denied) ---'
SELECT * FROM reserva LIMIT 1;

\echo '--- 11. Views e funcoes permitidas ---'
SELECT count(*) FROM v_agenda_dia;
SELECT taxa_ocupacao(1, date '2026-09-01') AS taxa_pct;

RESET ROLE;
\echo '--- 12. Auditoria: ultimas linhas do log ---'
SELECT id, reserva_id, operacao, usuario_bd, em FROM log_reserva ORDER BY id DESC LIMIT 6;
