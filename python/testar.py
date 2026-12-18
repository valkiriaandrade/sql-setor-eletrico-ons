"""
Roda os testes de qualidade de dados (tests/testes_qualidade.sql) e
termina com erro se algum falhar. Assim a automação para antes de publicar
dado quebrado.

Uso:
  python python/testar.py
"""
import os
import sys

import psycopg

ARQ = os.path.join(os.path.dirname(__file__), "..", "tests", "testes_qualidade.sql")


def main():
    with psycopg.connect(
        host=os.getenv("PGHOST", "localhost"),
        port=int(os.getenv("PGPORT", "5433")),
        dbname=os.getenv("PGDATABASE", "ons"),
        user=os.getenv("PGUSER", "postgres"),
        password=os.getenv("PGPASSWORD"),
        autocommit=True,
    ) as conn:
        sql = open(ARQ, encoding="utf-8").read()
        conn.execute(sql.split("SELECT * FROM gold.testes_qualidade;")[0])
        linhas = conn.execute("SELECT teste, regra, falhas, status FROM gold.testes_qualidade").fetchall()
    for teste, regra, falhas, status in linhas:
        print(f"{status:7} {teste:28} {falhas:>5}  {regra}")
    falhou = [l for l in linhas if l[3] != "OK"]
    print(f"\n{len(linhas) - len(falhou)} de {len(linhas)} testes passaram.")
    sys.exit(1 if falhou else 0)


if __name__ == "__main__":
    main()
