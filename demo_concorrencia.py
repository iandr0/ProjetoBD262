
import os, random, threading, time
from datetime import datetime, timedelta, timezone
import psycopg

DSN = (f"host={os.getenv('PGHOST','localhost')} dbname={os.getenv('PGDATABASE','reservas')} "
       f"user={os.getenv('PGUSER','app_reservas')} password={os.getenv('PGPASSWORD','app123')}")
SALA = 5
dia = datetime.now(timezone.utc).replace(minute=0, second=0, microsecond=0) + timedelta(days=random.randint(60, 300))
T0 = time.time()
a_pronta = threading.Event()
resultado = {}


def log(quem, msg):
    print(f"[{time.time()-T0:5.1f}s] Sessão {quem}: {msg}", flush=True)


def sessao_a():
    with psycopg.connect(DSN) as conn:             
        cur = conn.cursor()
        cur.execute("SELECT criar_reserva(%s,%s,%s,%s,%s)", (1, SALA, dia, dia + timedelta(hours=1), 10))
        resultado["id"] = cur.fetchone()[0]
        log("A", f"reservou 10h-11h (id={resultado['id']}) e AINDA NAO deu COMMIT")
        a_pronta.set()
        time.sleep(5)
        conn.commit()
        log("A", "COMMIT")


def sessao_b():
    a_pronta.wait()
    time.sleep(1)
    with psycopg.connect(DSN) as conn:
        cur = conn.cursor()
        log("B", "tentando 10h30-11h30 na mesma sala... (vai ficar esperando)")
        try:
            cur.execute("SELECT criar_reserva(%s,%s,%s,%s,%s)", (2, SALA, dia + timedelta(minutes=30),
                                                                  dia + timedelta(minutes=90), 10))
            conn.commit()
            log("B", "SUCESSO (nao deveria acontecer)")
        except psycopg.Error as e:
            conn.rollback()
            log("B", f"FALHOU: {e.diag.message_primary}")


ta, tb = threading.Thread(target=sessao_a), threading.Thread(target=sessao_b)
ta.start(); tb.start(); ta.join(); tb.join()

with psycopg.connect(DSN) as conn:
    conn.execute("SELECT cancelar_reserva(%s, %s)", (resultado["id"], 1))
    log("A", "reserva de teste cancelada (limpeza)")
