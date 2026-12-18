"""
Carga dos dados da CCEE (PLD e garantia física) na camada bronze.

Os CSVs já vêm prontos na pasta data/ (baixados do portal de dados
abertos da CCEE em dez/2026), então o caminho normal é só carregar:

  python python/ingestao_ccee.py

Para baixar a versão mais nova antes de carregar:

  python python/ingestao_ccee.py --atualizar

O --atualizar usa a API do portal (CKAN, a mesma ferramenta de vários
portais de dados abertos):
  - package_show   lista os arquivos (um por ano) de um conjunto de dados;
  - datastore_search devolve as linhas de cada arquivo em JSON, em páginas.
Se o portal recusar o acesso pelo script, baixe os CSVs pelo navegador em
https://dadosabertos.ccee.org.br e salve em data/ com os nomes abaixo.

Como no ingestao_ons.py, a senha vem da variável de ambiente PGPASSWORD e a
carga é idempotente: a tabela é esvaziada e recarregada inteira (são poucas
linhas, então não vale a pena apagar por ano).
"""
import argparse
import csv
import json
import os
import urllib.parse
import urllib.request

import psycopg

API = "https://dadosabertos.ccee.org.br/api/3/action"
PASTA_DADOS = os.path.join(os.path.dirname(__file__), "..", "data")

# arquivo em data/, tabela bronze, conjunto no portal e colunas que interessam
CONJUNTOS = [
    ("ccee_pld_mensal.csv", "bronze.pld_mensal", "pld_media_mensal",
     ["MES_REFERENCIA", "SUBMERCADO", "PLD_MEDIA_MES"]),
    ("ccee_gf_mre_submercado.csv", "bronze.gf_mre_submercado", "garantia_fisica_sazo_mre_submercado",
     ["MES_REFERENCIA", "SUBMERCADO", "GARANTIA_FISICA_SAZO_MRE_OPCOM"]),
    ("ccee_mre_mensal.csv", "bronze.mre_mensal", "mre_mensal",
     ["MES_REFERENCIA", "GARANTIA_FISICA_SAZONALIZADA_MRE", "GARANTIA_FISICA_REDE_BASICA",
      "FATOR_REDUCAO_ACUMULADO", "CUSTO_MRE"]),
    ("ccee_gf_fonte.csv", "bronze.gf_fonte", "garantia_fisica_fonte",
     ["MES_REFERENCIA", "FONTE_PRIMARIA", "GARANTIA_FISICA_CENTRO_GRAVIDADE"]),
]


def conectar():
    return psycopg.connect(
        host=os.getenv("PGHOST", "localhost"),
        port=int(os.getenv("PGPORT", "5433")),
        dbname=os.getenv("PGDATABASE", "ons"),
        user=os.getenv("PGUSER", "postgres"),
        password=os.getenv("PGPASSWORD"),
    )


def chamar_api(acao, **params):
    url = f"{API}/{acao}?{urllib.parse.urlencode(params)}"
    with urllib.request.urlopen(url, timeout=120) as resp:
        resposta = json.load(resp)
    if not resposta.get("success"):
        raise RuntimeError(f"A API respondeu com erro em {url}")
    return resposta["result"]


def baixar_conjunto(conjunto, colunas):
    """Devolve todas as linhas de todos os anos de um conjunto da CCEE."""
    linhas = []
    for recurso in chamar_api("package_show", id=conjunto)["resources"]:
        if not recurso.get("datastore_active"):
            # alguns anos só existem como arquivo para download, sem API
            print(f"  {recurso['name']}: sem API, baixe pelo portal se precisar")
            continue
        inicio = 0
        while True:
            pagina = chamar_api("datastore_search", resource_id=recurso["id"],
                                limit=1000, offset=inicio, fields=",".join(colunas))
            registros = pagina["records"]
            linhas += [[r[c] for c in colunas] for r in registros]
            inicio += len(registros)
            if not registros or inicio >= pagina["total"]:
                break
        print(f"  {recurso['name']}: {inicio} linhas")
    linhas.sort()
    return linhas


def salvar_csv(caminho, colunas, linhas):
    with open(caminho, "w", newline="", encoding="utf-8") as f:
        escritor = csv.writer(f, delimiter=";")
        escritor.writerow(colunas)
        escritor.writerows(linhas)


def carregar(conn, tabela, caminho):
    with open(caminho, encoding="utf-8") as f:
        conteudo = f.read()
    with conn.cursor() as cur:
        cur.execute(f"TRUNCATE {tabela}")
        sql = f"COPY {tabela} FROM STDIN WITH (FORMAT csv, HEADER true, DELIMITER ';')"
        with cur.copy(sql) as copy:
            copy.write(conteudo)
        cur.execute(f"SELECT count(*) FROM {tabela}")
        total = cur.fetchone()[0]
    conn.commit()
    print(f"{tabela}: {total} linhas carregadas")


def carregar_forward(conn):
    """Carrega data/curva_forward.csv, se alguém tiver preenchido."""
    caminho = os.path.join(PASTA_DADOS, "curva_forward.csv")
    with open(caminho, encoding="utf-8") as f:
        if sum(1 for _ in f) <= 1:
            print("bronze.curva_forward: arquivo só com cabeçalho, nada a carregar")
            return
    carregar(conn, "bronze.curva_forward", caminho)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--atualizar", action="store_true",
                        help="baixa os dados mais novos da API da CCEE antes de carregar")
    args = parser.parse_args()

    with conectar() as conn:
        for arquivo, tabela, conjunto, colunas in CONJUNTOS:
            caminho = os.path.join(PASTA_DADOS, arquivo)
            if args.atualizar:
                print(f"Baixando {conjunto}...")
                salvar_csv(caminho, colunas, baixar_conjunto(conjunto, colunas))
            carregar(conn, tabela, caminho)
        carregar_forward(conn)


if __name__ == "__main__":
    main()
