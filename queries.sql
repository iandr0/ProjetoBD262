SELECT s.nome, s.tipo, count(*) AS reservas_ativas
FROM reserva r JOIN sala s ON s.id = r.sala_id
WHERE r.status = 'ATIVA'
GROUP BY s.nome, s.tipo
HAVING count(*) > 340
ORDER BY reservas_ativas DESC;

SELECT u.nome, t.qtd
FROM (SELECT usuario_id, count(*) AS qtd FROM reserva GROUP BY usuario_id) t
JOIN usuario u ON u.id = t.usuario_id
WHERE t.qtd > (SELECT avg(qtd) FROM (SELECT count(*) AS qtd FROM reserva GROUP BY usuario_id) m)
ORDER BY t.qtd DESC
LIMIT 10;

WITH horas AS (
  SELECT usuario_id, sala_id, extract(epoch FROM upper(periodo) - lower(periodo)) / 3600 AS h
  FROM reserva WHERE status = 'ATIVA'
)
SELECT u.perfil, s.tipo, round(sum(h.h)) AS horas_totais
FROM horas h
JOIN usuario u ON u.id = h.usuario_id
JOIN sala s    ON s.id = h.sala_id
GROUP BY u.perfil, s.tipo
ORDER BY u.perfil, s.tipo;

SELECT * FROM (
  SELECT mes, sala, horas_reservadas, pct_ocupacao,
         RANK() OVER (PARTITION BY mes ORDER BY horas_reservadas DESC) AS posicao
  FROM mv_ocupacao_mensal
) x
WHERE posicao <= 3
ORDER BY mes, posicao;

SELECT s.nome,
       round(100.0 * count(*) FILTER (WHERE r.status = 'CANCELADA') / count(*), 1) AS pct_cancelamento,
       round(avg(100.0 * count(*) FILTER (WHERE r.status = 'CANCELADA') / count(*)) OVER (), 1) AS media_geral
FROM reserva r JOIN sala s ON s.id = r.sala_id
GROUP BY s.nome
ORDER BY pct_cancelamento DESC
LIMIT 10;
