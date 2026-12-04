
import os
import psycopg

DSN = (f"host={os.getenv('PGHOST', 'localhost')} port={os.getenv('PGPORT', '5432')} "
       f"dbname={os.getenv('PGDATABASE', 'reservas')} user={os.getenv('PGUSER', 'app_reservas')} "
       f"password={os.getenv('PGPASSWORD', 'app123')}")


def run(conn, sql, params=()):
    """Executa uma instrucao. Em erro, desfaz e mostra a mensagem do banco (RAISE EXCEPTION)."""
    try:
        with conn.cursor() as cur:
            cur.execute(sql, params)
            rows = cur.fetchall() if cur.description else []
        conn.commit()
        return rows
    except psycopg.Error as e:
        conn.rollback()
        print("ERRO:", e.diag.message_primary or e)
        return None


def ask_int(prompt):
    while True:
        try:
            return int(input(prompt))
        except ValueError:
            print("Digite um número inteiro.")


def agenda(conn):
    rows = run(conn,
               "SELECT inicio, fim, responsavel, participantes FROM v_agenda_dia "
               "WHERE sala_id = %s AND dia = %s::date ORDER BY inicio",
               (ask_int("Sala (id): "), input("Dia (AAAA-MM-DD): ")))
    if rows == []:
        print("Nenhuma reserva nesse dia.")
    for ini, fim, resp, qtd in rows or []:
        print(f"  {ini:%H:%M}-{fim:%H:%M}  {resp}  ({qtd} pessoas)")


def reservar(conn):
    rows = run(conn,
               "SELECT criar_reserva(%s::int, %s::int, %s::timestamptz, %s::timestamptz, %s::int)",
               (ask_int("Usuario (id): "), ask_int("Sala (id): "),
                input("Inicio (AAAA-MM-DD HH:MM-03): "), input("Fim    (AAAA-MM-DD HH:MM-03): "),
                ask_int("Participantes: ")))
    if rows:
        print("Reserva criada, id =", rows[0][0])


def cancelar(conn):
    rows = run(conn, "SELECT cancelar_reserva(%s::bigint, %s::int)",
               (ask_int("Reserva (id): "), ask_int("Seu id de usuário: ")))
    if rows is not None:
        print("Reserva cancelada.")


def ocupacao(conn):
    mes = input("Mes (AAAA-MM): ") + "-01"
    rows = run(conn,
               "SELECT sala, qtd_reservas, horas_reservadas, pct_ocupacao FROM mv_ocupacao_mensal "
               "WHERE mes = %s::date ORDER BY pct_ocupacao DESC", (mes,))
    if rows == []:
        print("Sem dados para esse mes.")
    for sala, qtd, horas, pct in rows or []:
        print(f"  {sala:<10} {qtd:>4} reservas  {horas:>6} h  {pct:>6}%")


def main():
    acoes = {"1": agenda, "2": reservar, "3": cancelar, "4": ocupacao}
    with psycopg.connect(DSN) as conn:
        while True:
            op = input("\n1-Agenda da sala  2-Reservar  3-Cancelar  4-Ocupação mensal  0-Sair > ").strip()
            if op == "0":
                break
            acoes.get(op, lambda c: print("Opção inválida."))(conn)


if __name__ == "__main__":
    main()
