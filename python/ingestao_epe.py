"""
Carga do Plano Decenal de Expansão de Energia 2035 (EPE) na camada bronze.

Os dois CSVs em data/ foram tirados da planilha de dados abertos do painel
do PDE 2035 (abas "Capacidade instalada total" e "Geração elétrica"):
https://www.epe.gov.br/pt/publicacoes-dados-abertos/dados-abertos/dados-abertos-do-painel-do-pde-2035

Quando sair um PDE novo, baixe a planilha, copie as abas para CSV com o
mesmo cabeçalho e rode de novo:

  python python/ingestao_epe.py
"""
import os

import psycopg

PASTA_DADOS = os.path.join(os.path.dirname(__file__), "..", "data")

ARQUIVOS = [
    ("epe_pde2035_capacidade.csv", "bronze.pde_capacidade"),
    ("epe_pde2035_geracao.csv", "bronze.pde_geracao"),
]


def main():
    with psycopg.connect(
        host=os.getenv("PGHOST", "localhost"),
        port=int(os.getenv("PGPORT", "5433")),
        dbname=os.getenv("PGDATABASE", "ons"),
        user=os.getenv("PGUSER", "postgres"),
        password=os.getenv("PGPASSWORD"),
    ) as conn:
        for arquivo, tabela in ARQUIVOS:
            with open(os.path.join(PASTA_DADOS, arquivo), encoding="utf-8") as f:
                conteudo = f.read()
            with conn.cursor() as cur:
                cur.execute(f"TRUNCATE {tabela}")
                with cur.copy(f"COPY {tabela} FROM STDIN WITH (FORMAT csv, HEADER true, DELIMITER ';')") as copy:
                    copy.write(conteudo)
                cur.execute(f"SELECT count(*) FROM {tabela}")
                print(f"{tabela}: {cur.fetchone()[0]} linhas carregadas")
            conn.commit()


if __name__ == "__main__":
    main()
