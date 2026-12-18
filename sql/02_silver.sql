-- =====================================================================
-- 02_silver.sql
-- Camada silver: dado limpo e padronizado, ainda na granularidade
-- original ou levemente agregado. Tudo como VIEW (não duplica dado).
--
-- Limpezas feitas aqui:
--   * trim() no id do subsistema: o ONS grava 'N ' (com espaço) em
--     alguns arquivos e 'N' em outros. Sem isso, os JOINs falham.
--   * nomes de subsistema padronizados
--   * conversão de MWmed horário para energia (MWh) e agregação mensal
-- =====================================================================

-- Dimensão subsistema (tabela pequena de apoio)
CREATE OR REPLACE VIEW silver.dim_subsistema AS
SELECT * FROM (VALUES
    ('N',   'Norte'),
    ('NE',  'Nordeste'),
    ('S',   'Sul'),
    ('SE',  'Sudeste/Centro-Oeste'),
    ('SIN', 'Sistema Interligado Nacional')
) AS t(id_subsistema, nome_subsistema);

-- Balanço horário limpo
CREATE OR REPLACE VIEW silver.balanco_horario AS
SELECT
    trim(id_subsistema)                 AS id_subsistema,
    din_instante,
    din_instante::date                  AS data,
    EXTRACT(HOUR FROM din_instante)::int AS hora,
    coalesce(val_gerhidraulica, 0)      AS ger_hidraulica_mw,
    coalesce(val_gertermica, 0)         AS ger_termica_mw,
    coalesce(val_gereolica, 0)          AS ger_eolica_mw,
    coalesce(val_gersolar, 0)           AS ger_solar_mw,
    val_carga                           AS carga_mw,
    val_intercambio                     AS intercambio_mw
FROM bronze.balanco_horario;

-- Geração e carga mensais por subsistema
-- Cada registro horário em MWmed equivale a MWh naquela hora; somando e
-- dividindo por 1000 temos GWh. A média dos registros dá o MWmed do mês.
CREATE OR REPLACE VIEW silver.geracao_mensal AS
SELECT
    id_subsistema,
    date_trunc('month', din_instante)::date AS mes,
    count(*)                                AS horas_com_dado,
    round(sum(ger_hidraulica_mw) / 1000, 1) AS hidraulica_gwh,
    round(sum(ger_termica_mw)    / 1000, 1) AS termica_gwh,
    round(sum(ger_eolica_mw)     / 1000, 1) AS eolica_gwh,
    round(sum(ger_solar_mw)      / 1000, 1) AS solar_gwh,
    round(sum(carga_mw)          / 1000, 1) AS carga_gwh,
    round(avg(carga_mw), 0)                 AS carga_mwmed,
    round(max(carga_mw), 0)                 AS carga_max_horaria_mw
FROM silver.balanco_horario
GROUP BY 1, 2;

-- Hidrologia mensal: ENA média (MWmed e % da MLT) e EAR no último dia do mês
CREATE OR REPLACE VIEW silver.hidrologia_mensal AS
WITH ena AS (
    SELECT trim(id_subsistema) AS id_subsistema,
           date_trunc('month', ena_data)::date AS mes,
           round(avg(ena_bruta_regiao_mwmed), 0)         AS ena_mwmed,
           round(avg(ena_bruta_regiao_percentualmlt), 1) AS ena_pct_mlt
    FROM bronze.ena_diaria
    GROUP BY 1, 2
),
ear AS (
    -- DISTINCT ON pega uma linha por grupo: aqui, o último dia de cada mês
    SELECT DISTINCT ON (trim(id_subsistema), date_trunc('month', ear_data))
           trim(id_subsistema)                    AS id_subsistema,
           date_trunc('month', ear_data)::date    AS mes,
           round(ear_verif_subsistema_percentual, 1) AS ear_pct_fim_mes
    FROM bronze.ear_diaria
    ORDER BY trim(id_subsistema), date_trunc('month', ear_data), ear_data DESC
)
SELECT ena.id_subsistema, ena.mes, ena.ena_mwmed, ena.ena_pct_mlt, ear.ear_pct_fim_mes
FROM ena
LEFT JOIN ear USING (id_subsistema, mes);

-- CMO mensal (média das semanas que começam no mês), R$/MWh
CREATE OR REPLACE VIEW silver.cmo_mensal AS
SELECT trim(id_subsistema) AS id_subsistema,
       date_trunc('month', din_instante)::date AS mes,
       round(avg(val_cmomediasemanal), 2)       AS cmo_medio_rs_mwh
FROM bronze.cmo_semanal
GROUP BY 1, 2;

-- Capacidade instalada: uma linha por unidade geradora, com fonte padronizada
CREATE OR REPLACE VIEW silver.capacidade_unidade AS
SELECT
    trim(id_subsistema) AS id_subsistema,
    trim(id_estado)     AS id_estado,
    nom_usina,
    CASE
        WHEN nom_tipousina = 'HIDROELÉTRICA' THEN 'Hidráulica'
        WHEN nom_tipousina = 'EOLIELÉTRICA'  THEN 'Eólica'
        WHEN nom_tipousina = 'FOTOVOLTAICA'  THEN 'Solar'
        WHEN nom_tipousina = 'NUCLEAR'       THEN 'Nuclear'
        WHEN nom_combustivel IN ('BIOMASSA')  THEN 'Biomassa'
        ELSE 'Térmica fóssil'
    END AS fonte,
    coalesce(dat_entradaoperacao, dat_entradateste) AS data_entrada,
    dat_desativacao,
    val_potenciaefetiva AS potencia_mw
FROM bronze.capacidade_geracao;

-- Curtailment mensal limpo
CREATE OR REPLACE VIEW silver.curtailment_mensal AS
SELECT
    CASE fonte WHEN 'EOLICA' THEN 'Eólica' ELSE 'Solar' END AS fonte,
    trim(id_subsistema) AS id_subsistema,
    trim(id_estado)     AS id_estado,
    nom_usina,
    mes,
    geracao_mwh,
    corte_total_mwh,
    corte_energetico_mwh,
    corte_confiabilidade_mwh,
    corte_eletrico_mwh
FROM bronze.curtailment_mensal;

-- ---------------------------------------------------------------------------
-- CCEE: o submercado vem por extenso; aqui vira a mesma sigla do ONS
-- (submercado da CCEE = subsistema do ONS) e o mês vira data.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW silver.pld_mensal AS
SELECT
    CASE submercado WHEN 'SUDESTE' THEN 'SE' WHEN 'SUL' THEN 'S'
                    WHEN 'NORDESTE' THEN 'NE' WHEN 'NORTE' THEN 'N' END AS id_subsistema,
    to_date(mes_referencia, 'YYYYMM') AS mes,
    pld_media_mes                     AS pld_rs_mwh
FROM bronze.pld_mensal;

CREATE OR REPLACE VIEW silver.gf_mre_mensal AS
SELECT
    CASE submercado WHEN 'SUDESTE' THEN 'SE' WHEN 'SUL' THEN 'S'
                    WHEN 'NORDESTE' THEN 'NE' WHEN 'NORTE' THEN 'N' END AS id_subsistema,
    to_date(mes_referencia, 'YYYYMM') AS mes,
    garantia_fisica_sazo_mre_opcom    AS gf_mre_mwmed
FROM bronze.gf_mre_submercado;

-- Piso e teto regulatórios do PLD (definidos pela ANEEL a cada ano).
-- Só o piso entra nas análises. Confira os valores na resolução do ano
-- antes de usar em trabalho real; 2026 fica em branco até ser conferido.
CREATE OR REPLACE VIEW silver.pld_limites AS
SELECT * FROM (VALUES
    (2017, 33.68), (2018, 40.16), (2019, 42.35), (2020, 39.68),
    (2021, 49.77), (2022, 55.70), (2023, 69.04), (2024, 61.07),
    (2025, 58.60), (2026, 57.31)
) AS t(ano, pld_piso_rs_mwh);

-- Garantia física por fonte, com nomes iguais aos da camada silver do ONS
CREATE OR REPLACE VIEW silver.gf_fonte_mensal AS
SELECT
    to_date(mes_referencia, 'YYYYMM') AS mes,
    CASE fonte_primaria
        WHEN 'Hidráulica'          THEN 'Hidráulica'
        WHEN 'Eólica'              THEN 'Eólica'
        WHEN 'Solar Fotovoltaica'  THEN 'Solar'
        ELSE fonte_primaria
    END                               AS fonte,
    garantia_fisica_centro_gravidade  AS gf_mwmed
FROM bronze.gf_fonte;
