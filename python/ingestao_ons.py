"""
Ingestão dos dados abertos do ONS para a camada bronze do PostgreSQL.

O que o script faz (pipeline ETL):
  1. Conecta no banco uma vez.
  2. Para cada conjunto de dados e cada ano:
     a. monta o link do arquivo no bucket público do ONS e baixa o CSV;
     b. apaga do banco as linhas daquele ano (idempotência: rodar duas vezes
        não duplica nada);
     c. carrega o CSV na tabela com COPY (carga em lote, muito mais rápida
        que INSERT linha a linha);
     d. registra quantas linhas entraram (log).
  3. Faz o commit no fim de cada arquivo (se der erro, o ano fica como estava).

Uso:
  pip install "psycopg[binary]"
  set PGPASSWORD=sua_senha        (Windows)   |   export PGPASSWORD=...  (Linux/Mac)
  python python/ingestao_ons.py                    # todos os conjuntos, todos os anos
  python python/ingestao_ons.py --anos 2024 2025   # só alguns anos

A senha não fica no código: vem da variável de ambiente PGPASSWORD.
"""
import argparse
import os
import urllib.error
import urllib.request
from datetime import date

import psycopg

BASE = "https://ons-aws-prod-opendata.s3.amazonaws.com/dataset"

# tabela de destino, pasta no bucket, padrão do nome do arquivo,
# coluna de data (para apagar o ano antes de recarregar) e primeiro ano disponível
CONJUNTOS = [
    ("bronze.balanco_horario", "balanco_energia_subsistema_ho", "BALANCO_ENERGIA_SUBSISTEMA_{ano}.csv", "din_instante", 2000),
    ("bronze.ena_diaria",      "ena_subsistema_di",             "ENA_DIARIO_SUBSISTEMA_{ano}.csv",      "ena_data",     2000),
    ("bronze.ear_diaria",      "ear_subsistema_di",             "EAR_DIARIO_SUBSISTEMA_{ano}.csv",      "ear_data",     2000),
    ("bronze.cmo_semanal",     "cmo_se",                        "CMO_SEMANAL_{ano}.csv",                "din_instante", 2005),
]


def conectar():
    return psycopg.connect(
        host=os.getenv("PGHOST", "localhost"),
        port=int(os.getenv("PGPORT", "5433")),
        dbname=os.getenv("PGDATABASE", "ons"),
        user=os.getenv("PGUSER", "postgres"),
        password=os.getenv("PGPASSWORD"),
    )


def baixar(url):
    """Baixa o arquivo e devolve o conteúdo em bytes (ou None se não existir)."""
    try:
        with urllib.request.urlopen(url, timeout=120) as resp:
            return resp.read()
    except urllib.error.HTTPError as erro:
        if erro.code in (403, 404):
            return None
        raise


def carregar_csv(conn, tabela, conteudo):
    """Carrega o CSV (separador ;) na tabela usando COPY."""
    sql = f"COPY {tabela} FROM STDIN WITH (FORMAT csv, HEADER true, DELIMITER ';')"
    with conn.cursor() as cur:
        with cur.copy(sql) as copy:
            copy.write(conteudo)


def carregar_ano(conn, tabela, pasta, arquivo, col_data, ano):
    url = f"{BASE}/{pasta}/{arquivo.format(ano=ano)}"
    conteudo = baixar(url)
    if conteudo is None:
        print(f"  {ano}: arquivo não encontrado, pulando")
        return
    with conn.cursor() as cur:
        cur.execute(f"DELETE FROM {tabela} WHERE EXTRACT(YEAR FROM {col_data}) = %s", (ano,))
        apagadas = cur.rowcount
    carregar_csv(conn, tabela, conteudo)
    with conn.cursor() as cur:
        cur.execute(f"SELECT COUNT(*) FROM {tabela} WHERE EXTRACT(YEAR FROM {col_data}) = %s", (ano,))
        linhas = cur.fetchone()[0]
    conn.commit()
    print(f"  {ano}: {linhas:>7} linhas carregadas (substituiu {apagadas})")


def carregar_capacidade(conn):
    """Cadastro de capacidade instalada: arquivo único, recarregado inteiro."""
    conteudo = baixar(f"{BASE}/capacidade-geracao/CAPACIDADE_GERACAO.csv")
    with conn.cursor() as cur:
        cur.execute("TRUNCATE bronze.capacidade_geracao")
    carregar_csv(conn, "bronze.capacidade_geracao", conteudo)
    with conn.cursor() as cur:
        cur.execute("SELECT COUNT(*) FROM bronze.capacidade_geracao")
        print(f"bronze.capacidade_geracao: {cur.fetchone()[0]} unidades geradoras")
    conn.commit()


def carregar_curtailment(conn, caminho_csv):
    """Curtailment já agregado por usina e mês (gerado por curtailment_ons.py)."""
    with open(caminho_csv, "rb") as f:
        conteudo = f.read()
    with conn.cursor() as cur:
        cur.execute("TRUNCATE bronze.curtailment_mensal")
    sql = "COPY bronze.curtailment_mensal FROM STDIN WITH (FORMAT csv, HEADER true, DELIMITER ';')"
    with conn.cursor() as cur:
        with cur.copy(sql) as copy:
            copy.write(conteudo)
        cur.execute("SELECT COUNT(*) FROM bronze.curtailment_mensal")
        print(f"bronze.curtailment_mensal: {cur.fetchone()[0]} linhas (usina x mês)")
    conn.commit()


def main():
    parser = argparse.ArgumentParser(description="Carrega dados do ONS no PostgreSQL")
    parser.add_argument("--anos", nargs="*", type=int, help="anos a carregar (padrão: todos)")
    args = parser.parse_args()

    ultimo_ano = date.today().year
    with conectar() as conn:
        for tabela, pasta, arquivo, col_data, primeiro_ano in CONJUNTOS:
            print(tabela)
            anos = args.anos or range(primeiro_ano, ultimo_ano + 1)
            for ano in anos:
                if ano >= primeiro_ano:
                    carregar_ano(conn, tabela, pasta, arquivo, col_data, ano)
        carregar_capacidade(conn)
        caminho = os.path.join(os.path.dirname(__file__), "..", "data", "curtailment_mensal.csv")
        if os.path.exists(caminho):
            carregar_curtailment(conn, caminho)


if __name__ == "__main__":
    main()
