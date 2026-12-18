"""
Gera data/curtailment_mensal.csv a partir dos dados de restrição de operação
(constrained-off) de usinas eólicas e solares publicados pelo ONS.

Por que um script separado?
  Os arquivos originais são de meia em meia hora, por usina, um arquivo por mês,
  com ~35 MB cada (eólica) e ~15-20 MB (solar). Carregar tudo no PostgreSQL
  seria pesado sem necessidade. Aqui o DuckDB lê cada CSV direto do arquivo
  baixado, agrega por usina e mês e grava só o resultado (~12 mil linhas).
  O CSV agregado já vem no repositório: rode este script só para atualizar.

Regras usadas:
  - val_geracaonaorealizadaapurada = energia que a usina deixou de gerar por
    ordem do ONS (apurada oficialmente). Está em MW médio de 30 min, então
    multiplicamos por 0,5 para ter MWh.
  - cod_razaorestricao: ENE = energética (sobra de energia no sistema),
    CNF = confiabilidade elétrica, REL = indisponibilidade externa (rede).
  - id_subsistema vem com espaço no fim em alguns arquivos: usamos trim().

Uso:
  pip install duckdb
  python python/curtailment_ons.py          (demora: baixa alguns GB)
"""
import os
import re
import tempfile
import urllib.request

import duckdb

BUCKET = "https://ons-aws-prod-opendata.s3.amazonaws.com"
PASTAS = {
    "EOLICA": "restricao_coff_eolica_tm",
    "FOTOVOLTAICA": "restricao_coff_fotovoltaica_tm",
}
SAIDA = os.path.join(os.path.dirname(__file__), "..", "data", "curtailment_mensal.csv")


def listar_arquivos(pasta):
    """Lista os CSVs de uma pasta do bucket (a listagem do S3 vem em XML)."""
    url = f"{BUCKET}/?list-type=2&prefix=dataset/{pasta}/"
    xml = urllib.request.urlopen(url, timeout=60).read().decode()
    return re.findall(r"<Key>([^<]+\.csv)</Key>", xml)


AGREGA = """
SELECT '{fonte}'                                         AS fonte,
       trim(id_subsistema)                               AS id_subsistema,
       id_estado,
       nom_usina,
       id_ons,
       date_trunc('month', din_instante::timestamp)::date AS mes,
       round(sum(val_geracao::double) * 0.5, 3)          AS geracao_mwh,
       round(sum(coalesce(val_geracaonaorealizadaapurada::double, 0)) * 0.5, 3) AS corte_total_mwh,
       round(sum(CASE WHEN cod_razaorestricao = 'ENE' THEN coalesce(val_geracaonaorealizadaapurada::double, 0) ELSE 0 END) * 0.5, 3) AS corte_energetico_mwh,
       round(sum(CASE WHEN cod_razaorestricao = 'CNF' THEN coalesce(val_geracaonaorealizadaapurada::double, 0) ELSE 0 END) * 0.5, 3) AS corte_confiabilidade_mwh,
       round(sum(CASE WHEN cod_razaorestricao = 'REL' THEN coalesce(val_geracaonaorealizadaapurada::double, 0) ELSE 0 END) * 0.5, 3) AS corte_eletrico_mwh
FROM read_csv('{arquivo}', delim=';', header=true, all_varchar=true, quote='"')
GROUP BY ALL
"""


def main():
    con = duckdb.connect()
    partes = []
    with tempfile.TemporaryDirectory() as tmp:
        for fonte, pasta in PASTAS.items():
            for chave in listar_arquivos(pasta):
                local = os.path.join(tmp, "mes.csv")
                urllib.request.urlretrieve(f"{BUCKET}/{chave}", local)
                destino = os.path.join(tmp, os.path.basename(chave).replace(".csv", ".parquet"))
                con.sql(f"COPY ({AGREGA.format(fonte=fonte, arquivo=local)}) TO '{destino}' (FORMAT parquet)")
                partes.append(destino)
                print("ok", os.path.basename(chave), flush=True)
        con.sql(f"""
            COPY (SELECT * FROM read_parquet('{tmp}/*.parquet') ORDER BY mes, fonte, nom_usina)
            TO '{SAIDA}' (HEADER, DELIMITER ';')
        """)
    print(f"{len(partes)} arquivos agregados em {SAIDA}")


if __name__ == "__main__":
    main()
