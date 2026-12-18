-- =====================================================================
-- 03_gold.sql
-- Camada gold: tabelas prontas para responder perguntas de negócio e
-- alimentar o Power BI. Uma view por tema.
-- =====================================================================

-- 1. Matriz de geração anual do SIN e participação de cada fonte
CREATE OR REPLACE VIEW gold.matriz_anual_sin AS
SELECT
    EXTRACT(YEAR FROM mes)::int AS ano,
    sum(hidraulica_gwh) AS hidraulica_gwh,
    sum(termica_gwh)    AS termica_gwh,
    sum(eolica_gwh)     AS eolica_gwh,
    sum(solar_gwh)      AS solar_gwh,
    sum(hidraulica_gwh + termica_gwh + eolica_gwh + solar_gwh) AS total_gwh,
    round(100 * sum(eolica_gwh + solar_gwh)
          / nullif(sum(hidraulica_gwh + termica_gwh + eolica_gwh + solar_gwh), 0), 1) AS pct_eolica_solar,
    round(100 * sum(hidraulica_gwh)
          / nullif(sum(hidraulica_gwh + termica_gwh + eolica_gwh + solar_gwh), 0), 1) AS pct_hidraulica
FROM silver.geracao_mensal
WHERE id_subsistema = 'SIN'
GROUP BY 1;

-- 2. Painel mensal por subsistema: geração, carga, hidrologia e preço
--    (é a tabela fato principal do Power BI)
CREATE OR REPLACE VIEW gold.painel_mensal AS
SELECT
    g.id_subsistema,
    d.nome_subsistema,
    g.mes,
    g.hidraulica_gwh, g.termica_gwh, g.eolica_gwh, g.solar_gwh,
    g.carga_gwh, g.carga_mwmed, g.carga_max_horaria_mw,
    h.ena_mwmed, h.ena_pct_mlt, h.ear_pct_fim_mes,
    c.cmo_medio_rs_mwh
FROM silver.geracao_mensal g
JOIN silver.dim_subsistema d   USING (id_subsistema)
LEFT JOIN silver.hidrologia_mensal h USING (id_subsistema, mes)
LEFT JOIN silver.cmo_mensal c        USING (id_subsistema, mes)
WHERE g.id_subsistema <> 'SIN';

-- 3. Expansão da oferta: potência que entrou em operação por ano e fonte,
--    e capacidade acumulada (soma corrente com window function)
CREATE OR REPLACE VIEW gold.expansao_capacidade AS
WITH entradas AS (
    SELECT EXTRACT(YEAR FROM data_entrada)::int AS ano,
           fonte,
           sum(potencia_mw) AS mw_adicionado
    FROM silver.capacidade_unidade
    WHERE data_entrada IS NOT NULL
      AND dat_desativacao IS NULL          -- só o que segue em operação
    GROUP BY 1, 2
)
SELECT ano, fonte,
       round(mw_adicionado, 0) AS mw_adicionado,
       round(sum(mw_adicionado) OVER (PARTITION BY fonte ORDER BY ano), 0) AS mw_acumulado
FROM entradas;

-- 4. Curtailment mensal por fonte e subsistema
CREATE OR REPLACE VIEW gold.curtailment_mensal AS
SELECT
    fonte, id_subsistema, mes,
    round(sum(geracao_mwh) / 1000, 1)              AS geracao_gwh,
    round(sum(corte_total_mwh) / 1000, 1)          AS corte_gwh,
    round(sum(corte_energetico_mwh) / 1000, 1)     AS corte_energetico_gwh,
    round(sum(corte_confiabilidade_mwh) / 1000, 1) AS corte_confiabilidade_gwh,
    round(sum(corte_eletrico_mwh) / 1000, 1)       AS corte_eletrico_gwh,
    -- % cortado = energia que deixou de ser gerada / (gerada + não gerada)
    round(100 * sum(corte_total_mwh)
          / nullif(sum(geracao_mwh + corte_total_mwh), 0), 1) AS pct_corte
FROM silver.curtailment_mensal
GROUP BY 1, 2, 3;

-- 5. Perfil horário médio por ano (para a "curva do pato" e a ponta)
CREATE OR REPLACE VIEW gold.perfil_horario_sin AS
SELECT
    EXTRACT(YEAR FROM din_instante)::int AS ano,
    hora,
    round(avg(carga_mw), 0)                               AS carga_mw,
    round(avg(ger_solar_mw), 0)                           AS solar_mw,
    round(avg(ger_eolica_mw), 0)                          AS eolica_mw,
    round(avg(carga_mw - ger_solar_mw - ger_eolica_mw), 0) AS carga_liquida_mw
FROM silver.balanco_horario
WHERE id_subsistema = 'SIN'
GROUP BY 1, 2;

-- Preço mensal: CMO (ONS) lado a lado com o PLD (CCEE), por subsistema.
-- O PLD é o CMO "com regras": tem piso e teto e é o preço que liquida o
-- mercado de curto prazo. A diferença entre os dois mostra quando o piso pesa.
CREATE OR REPLACE VIEW gold.preco_mensal AS
SELECT
    p.id_subsistema,
    p.mes,
    c.cmo_medio_rs_mwh,
    p.pld_rs_mwh,
    l.pld_piso_rs_mwh,
    (p.pld_rs_mwh <= l.pld_piso_rs_mwh * 1.01) AS pld_no_piso
FROM silver.pld_mensal p
LEFT JOIN silver.cmo_mensal  c ON c.id_subsistema = p.id_subsistema AND c.mes = p.mes
LEFT JOIN silver.pld_limites l ON l.ano = EXTRACT(YEAR FROM p.mes);

-- GSF aproximado: geração hidráulica verificada (ONS) ÷ garantia física
-- do MRE (CCEE). O GSF oficial usa só as usinas do MRE e a geração medida
-- na CCEE; aqui é uma aproximação para enxergar a tendência.
CREATE OR REPLACE VIEW gold.gsf_aproximado AS
WITH hidro AS (
    SELECT id_subsistema, mes,
           hidraulica_gwh * 1000 / horas_com_dado AS hidraulica_mwmed
    FROM silver.geracao_mensal
)
SELECT g.id_subsistema, g.mes,
       round(h.hidraulica_mwmed, 0)                     AS hidraulica_mwmed,
       round(g.gf_mre_mwmed, 0)                         AS gf_mre_mwmed,
       round(h.hidraulica_mwmed / g.gf_mre_mwmed, 3)    AS gsf_aprox
FROM silver.gf_mre_mensal g
JOIN hidro h ON h.id_subsistema = g.id_subsistema AND h.mes = g.mes;

-- ---------------------------------------------------------------------------
-- RISCO E PORTFÓLIO: insumos mensais (o "cenário" de cada mês observado)
-- ---------------------------------------------------------------------------

-- Fator de capacidade das eólicas do Nordeste: geração verificada (ONS) ÷
-- capacidade instalada no mês. O "potencial" devolve a energia cortada
-- (curtailment), ou seja, quanto o vento teria permitido gerar.
CREATE OR REPLACE VIEW gold.eolica_ne_mensal AS
WITH meses AS (
    SELECT mes, horas_com_dado AS horas,
           eolica_gwh * 1000 / horas_com_dado AS geracao_mwmed
    FROM silver.geracao_mensal
    WHERE id_subsistema = 'NE' AND mes >= DATE '2021-10-01'
),
capacidade AS (
    SELECT m.mes, sum(c.potencia_mw) AS capacidade_mw
    FROM meses m
    JOIN silver.capacidade_unidade c
      ON c.fonte = 'Eólica' AND c.id_subsistema = 'NE'
     AND c.data_entrada < m.mes + INTERVAL '1 month'
    GROUP BY m.mes
),
corte AS (
    SELECT mes, sum(corte_total_mwh) / nullif(sum(corte_total_mwh + geracao_mwh), 0) AS pct_corte
    FROM silver.curtailment_mensal
    WHERE fonte = 'Eólica' AND id_subsistema = 'NE'
    GROUP BY mes
)
SELECT m.mes, m.horas,
       round(c.capacidade_mw, 0)                                    AS capacidade_mw,
       round(m.geracao_mwmed, 0)                                    AS geracao_mwmed,
       round(m.geracao_mwmed / c.capacidade_mw, 4)                  AS fc_verificado,
       round(coalesce(k.pct_corte, 0), 4)                           AS pct_corte,
       round(m.geracao_mwmed / c.capacidade_mw / (1 - coalesce(k.pct_corte, 0)), 4) AS fc_potencial
FROM meses m
JOIN capacidade c USING (mes)
LEFT JOIN corte k USING (mes);

-- Um cenário por mês com tudo o que move o resultado de um gerador:
-- preço (PLD SE e NE), hidrologia (GSF) e vento (fator de capacidade e corte).
-- Só entram os meses em que as três fontes existem (out/2023 em diante).
CREATE OR REPLACE VIEW gold.cenarios_mensais AS
WITH gsf AS (
    SELECT mes, sum(hidraulica_mwmed) / sum(gf_mre_mwmed) AS gsf
    FROM gold.gsf_aproximado GROUP BY mes
)
SELECT e.mes, e.horas,
       se.pld_rs_mwh  AS pld_se,
       ne.pld_rs_mwh  AS pld_ne,
       round(g.gsf, 4) AS gsf,
       e.fc_potencial,
       e.pct_corte
FROM gold.eolica_ne_mensal e
JOIN gsf g USING (mes)
JOIN silver.pld_mensal se ON se.mes = e.mes AND se.id_subsistema = 'SE'
JOIN silver.pld_mensal ne ON ne.mes = e.mes AND ne.id_subsistema = 'NE';

-- Premissas das carteiras (edite aqui para testar outros cenários).
-- São hipotéticas: servem para mostrar o método, não para avaliar um ativo real.
CREATE OR REPLACE VIEW gold.premissas_portfolio AS
SELECT * FROM (VALUES
    ('eolica_mw',            100.0),  -- parque eólico no Nordeste
    ('eolica_gf_mwmed',       45.0),  -- garantia física do parque
    ('hidro_gf_mwmed',       100.0),  -- hidrelétrica no MRE (Sudeste)
    ('preco_contrato',       200.0),  -- R$/MWh, venda no Sudeste
    ('venda_so_eolica',       45.0),  -- MWmed vendidos por cada carteira
    ('venda_so_hidro',        95.0),
    ('venda_hidro_eolica',   140.0)
) AS t(premissa, valor);

-- Resultado mensal de três carteiras, com os cenários reais de cada mês.
-- Resultado = receita do contrato + liquidação da diferença no curto prazo:
--   (geração - contrato) x horas x PLD do submercado onde a energia está.
-- O contrato é entregue no SE; a eólica gera no NE (risco de submercado).
CREATE OR REPLACE VIEW gold.portfolio_mensal AS
WITH p AS (
    SELECT max(valor) FILTER (WHERE premissa = 'eolica_mw')          AS eol_mw,
           max(valor) FILTER (WHERE premissa = 'hidro_gf_mwmed')     AS hid_gf,
           max(valor) FILTER (WHERE premissa = 'preco_contrato')     AS preco,
           max(valor) FILTER (WHERE premissa = 'venda_so_eolica')    AS v_eol,
           max(valor) FILTER (WHERE premissa = 'venda_so_hidro')     AS v_hid,
           max(valor) FILTER (WHERE premissa = 'venda_hidro_eolica') AS v_mix
    FROM gold.premissas_portfolio
),
base AS (
    SELECT c.*,
           p.eol_mw * c.fc_potencial * (1 - c.pct_corte) AS eol_mwmed,   -- geração eólica entregue
           p.hid_gf * c.gsf                              AS hid_mwmed,   -- energia alocada pelo MRE
           p.*
    FROM gold.cenarios_mensais c CROSS JOIN p
),
carteiras AS (
    SELECT mes, horas, pld_se, pld_ne, 'Só eólica' AS carteira,
           0::numeric AS hid_mwmed, eol_mwmed, v_eol AS venda_mwmed, preco FROM base
    UNION ALL
    SELECT mes, horas, pld_se, pld_ne, 'Só hídrica', hid_mwmed, 0, v_hid, preco FROM base
    UNION ALL
    SELECT mes, horas, pld_se, pld_ne, 'Hídrica + eólica', hid_mwmed, eol_mwmed, v_mix, preco FROM base
)
SELECT mes, carteira,
       round(venda_mwmed * horas * preco / 1e6, 3)                               AS receita_contrato_rs_mi,
       round(((hid_mwmed - venda_mwmed) * pld_se + eol_mwmed * pld_ne) * horas / 1e6, 3) AS liquidacao_rs_mi,
       round((venda_mwmed * preco + (hid_mwmed - venda_mwmed) * pld_se + eol_mwmed * pld_ne)
             * horas / 1e6, 3)                                                   AS resultado_rs_mi
FROM carteiras;

-- PDE 2035 lado a lado com o que o ONS verificou (só 2025, o ano-base)
CREATE OR REPLACE VIEW gold.pde_capacidade_fonte AS
SELECT ano,
       CASE fonte WHEN 'Solar centralizada' THEN 'Solar' WHEN 'Hidrelétrica' THEN 'Hidráulica'
                  WHEN 'MMGD (renováveis)' THEN 'Geração distribuída' ELSE fonte END AS fonte,
       capacidade_gw
FROM bronze.pde_capacidade;
