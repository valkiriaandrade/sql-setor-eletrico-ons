-- =====================================================================
-- 04_analises.sql
-- Perguntas de negócio respondidas em SQL. Cada bloco traz a pergunta,
-- a técnica de SQL usada e a consulta. Só consulta: pode rodar à vontade.
-- No psql:  \i sql/04_analises.sql
-- =====================================================================


-- ---------------------------------------------------------------------
-- 0. QUALIDADE DOS DADOS
-- Técnica: agregação, COUNT com filtro, comparação com o esperado
-- ---------------------------------------------------------------------

-- 0a. Horas faltando no balanço por ano e subsistema (esperado: 8760 ou 8784)
--     Resultado: de 2000 a 2018 falta 1 hora por ano em todos os subsistemas.
--     É o dia em que começava o horário de verão (o relógio pulava 1 hora);
--     ele acabou em 2019 e a falha some. O Norte ainda perde 1 dia em 2014 e 2015.
SELECT EXTRACT(YEAR FROM din_instante)::int AS ano,
       id_subsistema,
       count(*) AS horas,
       CASE WHEN EXTRACT(YEAR FROM din_instante)::int % 4 = 0 THEN 8784 ELSE 8760 END
         - count(*) AS horas_faltando
FROM silver.balanco_horario
WHERE EXTRACT(YEAR FROM din_instante) < EXTRACT(YEAR FROM current_date)
GROUP BY 1, 2
HAVING CASE WHEN EXTRACT(YEAR FROM din_instante)::int % 4 = 0 THEN 8784 ELSE 8760 END - count(*) <> 0
ORDER BY 1, 2;

-- 0b. O id do subsistema vem com espaço em alguns arquivos? (motivo do trim na silver)
SELECT '[' || id_subsistema || ']' AS id_como_vem, count(*) AS linhas
FROM bronze.ena_diaria
GROUP BY 1
ORDER BY 1;


-- ---------------------------------------------------------------------
-- 1. EXPANSÃO DA OFERTA: quanto eólica e solar já representam da geração?
-- Técnica: view gold + window function LAG para a variação ano a ano
-- ---------------------------------------------------------------------
SELECT ano,
       pct_hidraulica,
       pct_eolica_solar,
       pct_eolica_solar - LAG(pct_eolica_solar) OVER (ORDER BY ano) AS ganho_pp_no_ano
FROM gold.matriz_anual_sin
ORDER BY ano;


-- ---------------------------------------------------------------------
-- 2. EXPANSÃO DA OFERTA: quantos MW de cada fonte entraram por ano desde 2015
--    e qual fonte mais cresceu em cada ano?
-- Técnica: CTE + RANK() OVER (PARTITION BY)
-- ---------------------------------------------------------------------
WITH ranking AS (
    SELECT ano, fonte, mw_adicionado,
           RANK() OVER (PARTITION BY ano ORDER BY mw_adicionado DESC) AS posicao
    FROM gold.expansao_capacidade
    WHERE ano BETWEEN 2015 AND EXTRACT(YEAR FROM current_date)
)
SELECT ano, fonte AS fonte_que_mais_cresceu, mw_adicionado
FROM ranking
WHERE posicao = 1
ORDER BY ano;


-- ---------------------------------------------------------------------
-- 3. DEMANDA: quanto a carga cresceu por ano em cada subsistema?
-- Técnica: CTE + LAG particionado por subsistema
-- ---------------------------------------------------------------------
WITH carga_anual AS (
    SELECT id_subsistema,
           EXTRACT(YEAR FROM mes)::int AS ano,
           round(avg(carga_mwmed), 0)  AS carga_mwmed
    FROM gold.painel_mensal
    WHERE mes < date_trunc('year', current_date)     -- só anos completos
    GROUP BY 1, 2
)
SELECT id_subsistema, ano, carga_mwmed,
       round(100.0 * (carga_mwmed - LAG(carga_mwmed) OVER w)
             / LAG(carga_mwmed) OVER w, 1) AS crescimento_pct
FROM carga_anual
WINDOW w AS (PARTITION BY id_subsistema ORDER BY ano)
ORDER BY id_subsistema, ano;


-- ---------------------------------------------------------------------
-- 4. PONTA E "CURVA DO PATO": como a solar mudou o perfil da carga líquida?
--    Compara 2019 com o último ano completo.
-- Técnica: agregação condicional (FILTER) para pivotar anos em colunas
-- ---------------------------------------------------------------------
SELECT hora,
       max(carga_liquida_mw) FILTER (WHERE ano = 2019) AS carga_liquida_2019,
       max(carga_liquida_mw) FILTER (WHERE ano = EXTRACT(YEAR FROM current_date) - 1) AS carga_liquida_ultimo_ano,
       max(solar_mw)         FILTER (WHERE ano = EXTRACT(YEAR FROM current_date) - 1) AS solar_ultimo_ano
FROM gold.perfil_horario_sin
GROUP BY hora
ORDER BY hora;

-- 4b. Rampa do fim da tarde: quanto a carga líquida sobe entre 16h e 19h, por ano
WITH perfil AS (
    SELECT ano,
           max(carga_liquida_mw) FILTER (WHERE hora = 16) AS h16,
           max(carga_liquida_mw) FILTER (WHERE hora = 19) AS h19
    FROM gold.perfil_horario_sin
    GROUP BY ano
)
SELECT ano, h16, h19, h19 - h16 AS rampa_mw
FROM perfil
WHERE ano >= 2015
ORDER BY ano;


-- ---------------------------------------------------------------------
-- 5. HIDROLOGIA x PREÇO: reservatório baixo deixa o CMO mais caro?
-- Técnica: corr() (correlação de Pearson) e agrupamento por faixa (CASE)
-- ---------------------------------------------------------------------
SELECT round(corr(ear_pct_fim_mes, cmo_medio_rs_mwh)::numeric, 2) AS correlacao_ear_cmo,
       round(corr(ena_pct_mlt, cmo_medio_rs_mwh)::numeric, 2)     AS correlacao_ena_cmo,
       count(*) AS meses
FROM gold.painel_mensal
WHERE id_subsistema = 'SE' AND cmo_medio_rs_mwh IS NOT NULL;

SELECT CASE
         WHEN ear_pct_fim_mes < 30 THEN '1. abaixo de 30%'
         WHEN ear_pct_fim_mes < 50 THEN '2. 30 a 50%'
         WHEN ear_pct_fim_mes < 70 THEN '3. 50 a 70%'
         ELSE                           '4. acima de 70%'
       END AS faixa_ear_se,
       count(*) AS meses,
       round(avg(cmo_medio_rs_mwh), 0) AS cmo_medio,
       round(percentile_cont(0.5) WITHIN GROUP (ORDER BY cmo_medio_rs_mwh)::numeric, 0) AS cmo_mediana
FROM gold.painel_mensal
WHERE id_subsistema = 'SE' AND cmo_medio_rs_mwh IS NOT NULL
GROUP BY 1
ORDER BY 1;


-- ---------------------------------------------------------------------
-- 6. ANOS SECOS: quais foram os anos de pior afluência no SE e o que
--    aconteceu com a térmica e o CMO?
-- Técnica: CTE + JOIN + RANK
-- ---------------------------------------------------------------------
WITH anual_se AS (
    SELECT EXTRACT(YEAR FROM mes)::int AS ano,
           round(avg(ena_pct_mlt), 1)      AS ena_pct_mlt,
           round(avg(cmo_medio_rs_mwh), 0) AS cmo_medio
    FROM gold.painel_mensal
    WHERE id_subsistema = 'SE' AND mes < date_trunc('year', current_date)
    GROUP BY 1
)
SELECT RANK() OVER (ORDER BY a.ena_pct_mlt) AS ranking_seca,
       a.ano, a.ena_pct_mlt, a.cmo_medio,
       m.termica_gwh,
       round(100 * m.termica_gwh / m.total_gwh, 1) AS pct_termica_sin
FROM anual_se a
JOIN gold.matriz_anual_sin m USING (ano)
ORDER BY ranking_seca
LIMIT 8;


-- ---------------------------------------------------------------------
-- 7. CURTAILMENT: quanto de eólica e solar foi cortado por mês, e por quê?
-- Técnica: agregação + participação percentual
-- ---------------------------------------------------------------------
SELECT fonte, mes,
       sum(geracao_gwh) AS geracao_gwh,
       sum(corte_gwh)   AS corte_gwh,
       round(100 * sum(corte_gwh) / nullif(sum(geracao_gwh + corte_gwh), 0), 1) AS pct_corte,
       round(100 * sum(corte_energetico_gwh)     / nullif(sum(corte_gwh), 0), 0) AS pct_razao_energetica,
       round(100 * sum(corte_confiabilidade_gwh) / nullif(sum(corte_gwh), 0), 0) AS pct_razao_confiabilidade,
       round(100 * sum(corte_eletrico_gwh)       / nullif(sum(corte_gwh), 0), 0) AS pct_razao_externa
FROM gold.curtailment_mensal
GROUP BY fonte, mes
ORDER BY fonte, mes;

-- 7b. Curtailment anual por subsistema e fonte
SELECT fonte, id_subsistema, EXTRACT(YEAR FROM mes)::int AS ano,
       round(sum(corte_gwh), 0) AS corte_gwh,
       round(100 * sum(corte_gwh) / nullif(sum(geracao_gwh + corte_gwh), 0), 1) AS pct_corte
FROM gold.curtailment_mensal
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3;

-- 7c. As 10 usinas (conjuntos) com mais energia cortada no último ano completo
SELECT nom_usina, fonte, id_estado,
       round(sum(corte_total_mwh) / 1000, 1) AS corte_gwh,
       round(100 * sum(corte_total_mwh) / nullif(sum(geracao_mwh + corte_total_mwh), 0), 1) AS pct_corte
FROM silver.curtailment_mensal
WHERE EXTRACT(YEAR FROM mes) = EXTRACT(YEAR FROM current_date) - 1
GROUP BY 1, 2, 3
ORDER BY corte_gwh DESC
LIMIT 10;


-- ---------------------------------------------------------------------
-- 8. SAZONALIDADE: em que mês cada subsistema tem a maior carga?
-- Técnica: CTE + ROW_NUMBER para pegar o "top 1" de cada grupo
-- ---------------------------------------------------------------------
WITH media_mes AS (
    SELECT id_subsistema,
           EXTRACT(MONTH FROM mes)::int AS mes_do_ano,
           round(avg(carga_mwmed), 0)   AS carga_mwmed
    FROM gold.painel_mensal
    WHERE mes >= DATE '2015-01-01' AND mes < date_trunc('year', current_date)
    GROUP BY 1, 2
),
ordenado AS (
    SELECT *, ROW_NUMBER() OVER (PARTITION BY id_subsistema ORDER BY carga_mwmed DESC) AS n
    FROM media_mes
)
SELECT id_subsistema, mes_do_ano AS mes_de_pico, carga_mwmed
FROM ordenado
WHERE n = 1
ORDER BY id_subsistema;


-- ---------------------------------------------------------------------
-- 9. TENDÊNCIA: média móvel de 12 meses da carga do SIN
--    (separa tendência de sazonalidade)
-- Técnica: window function com moldura (ROWS BETWEEN)
-- ---------------------------------------------------------------------
-- (a média é calculada sobre a série inteira; o WHERE de fora só encurta a tela.
--  Repare na queda de 2001: o racionamento.)
SELECT *
FROM (
    SELECT mes,
           carga_mwmed,
           round(avg(carga_mwmed) OVER (ORDER BY mes ROWS BETWEEN 11 PRECEDING AND CURRENT ROW), 0)
             AS media_movel_12m
    FROM silver.geracao_mensal
    WHERE id_subsistema = 'SIN'
) t
WHERE mes >= DATE '2021-01-01' OR mes BETWEEN DATE '2001-01-01' AND DATE '2002-12-01'
ORDER BY mes;


-- ---------------------------------------------------------------------
-- 10. RESERVATÓRIO NO INÍCIO DO ANO: com quanto de EAR cada subsistema
--     começou o 1º trimestre (Q1), ano a ano, e quanto encheu até 31/mar?
--     O início do Q1 é o ponto de partida do período úmido no SE/CO: começar
--     baixo aumenta o risco de térmica e de preço alto no resto do ano.
-- Técnica: CTE + FILTER para pivotar subsistemas em colunas + média ponderada
-- ---------------------------------------------------------------------
WITH ear AS (
    SELECT trim(id_subsistema)            AS id_subsistema,
           ear_data,
           ear_verif_subsistema_mwmes     AS ear_mwmes,
           ear_max_subsistema             AS ear_max_mwmes,
           ear_verif_subsistema_percentual AS ear_pct
    FROM bronze.ear_diaria
),
marcos AS (     -- só o 1º de janeiro e o 31 de março de cada ano
    SELECT EXTRACT(YEAR FROM ear_data)::int AS ano, *
    FROM ear
    WHERE EXTRACT(MONTH FROM ear_data) = 1 AND EXTRACT(DAY FROM ear_data) = 1
       OR EXTRACT(MONTH FROM ear_data) = 3 AND EXTRACT(DAY FROM ear_data) = 31
)
SELECT ano,
       round(max(ear_pct) FILTER (WHERE id_subsistema = 'SE' AND EXTRACT(MONTH FROM ear_data) = 1), 1) AS se_inicio_q1,
       round(max(ear_pct) FILTER (WHERE id_subsistema = 'S'  AND EXTRACT(MONTH FROM ear_data) = 1), 1) AS s_inicio_q1,
       round(max(ear_pct) FILTER (WHERE id_subsistema = 'NE' AND EXTRACT(MONTH FROM ear_data) = 1), 1) AS ne_inicio_q1,
       round(max(ear_pct) FILTER (WHERE id_subsistema = 'N'  AND EXTRACT(MONTH FROM ear_data) = 1), 1) AS n_inicio_q1,
       -- SIN: soma da energia armazenada ÷ soma da capacidade (não é a média das %)
       round(100 * sum(ear_mwmes)     FILTER (WHERE EXTRACT(MONTH FROM ear_data) = 1)
                 / sum(ear_max_mwmes) FILTER (WHERE EXTRACT(MONTH FROM ear_data) = 1), 1) AS sin_inicio_q1,
       round(max(ear_pct) FILTER (WHERE id_subsistema = 'SE' AND EXTRACT(MONTH FROM ear_data) = 3)
           - max(ear_pct) FILTER (WHERE id_subsistema = 'SE' AND EXTRACT(MONTH FROM ear_data) = 1), 1) AS se_ganho_q1_pp
FROM marcos
GROUP BY ano
ORDER BY ano;


-- ---------------------------------------------------------------------
-- 11. IMPACTO FINANCEIRO DO CURTAILMENT: quanto vale a energia cortada?
--     Valoriza cada MWh cortado pelo CMO do subsistema e do mês da usina.
--     É o VALOR DA ENERGIA no mercado de curto prazo, não a perda de receita
--     do gerador: contratos, ressarcimentos e o PLD (que tem piso) mudam a conta.
--     Repare que em 2023 o CMO ficou perto de zero e o valor some: num estudo
--     de verdade use o PLD da CCEE, que nunca fica abaixo do piso (pergunta 14).
-- Técnica: JOIN entre fatos de granularidades diferentes (usina x mês com subsistema x mês)
-- ---------------------------------------------------------------------
SELECT c.fonte,
       c.id_subsistema,
       EXTRACT(YEAR FROM c.mes)::int                                   AS ano,
       round(sum(c.corte_total_mwh) / 1000, 0)                         AS corte_gwh,
       round(sum(c.corte_total_mwh * m.cmo_medio_rs_mwh) / 1e6, 0)     AS valor_ao_cmo_rs_milhoes,
       round(sum(c.corte_total_mwh * m.cmo_medio_rs_mwh)
             / nullif(sum(c.corte_total_mwh), 0), 0)                   AS cmo_ponderado_rs_mwh
FROM silver.curtailment_mensal c
JOIN silver.cmo_mensal m USING (id_subsistema, mes)
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3;


-- ---------------------------------------------------------------------
-- 12. BATERIAS (BESS) PARA A PONTA: quantos MW e MWh de bateria seriam
--     necessários para cortar 5, 10 ou 15 GW do pico da carga líquida?
--     Conta simples com o perfil médio do último ano completo: a energia é a
--     área da curva acima do novo teto. Não considera perdas nem dias atípicos.
-- Técnica: CROSS JOIN com uma lista de cenários (VALUES) + greatest()
-- ---------------------------------------------------------------------
WITH perfil AS (
    SELECT hora, carga_liquida_mw
    FROM gold.perfil_horario_sin
    WHERE ano = EXTRACT(YEAR FROM current_date) - 1
),
pico AS (SELECT max(carga_liquida_mw) AS pico_mw FROM perfil),
cenarios AS (SELECT * FROM (VALUES (5000), (10000), (15000)) AS v(reducao_mw))
SELECT c.reducao_mw                                                   AS potencia_bess_mw,
       p.pico_mw - c.reducao_mw                                       AS novo_teto_mw,
       sum(greatest(f.carga_liquida_mw - (p.pico_mw - c.reducao_mw), 0)) AS energia_bess_mwh,
       round(sum(greatest(f.carga_liquida_mw - (p.pico_mw - c.reducao_mw), 0)) / c.reducao_mw, 1) AS duracao_h
FROM cenarios c
CROSS JOIN pico p
CROSS JOIN perfil f
GROUP BY c.reducao_mw, p.pico_mw
ORDER BY c.reducao_mw;


-- =====================================================================
-- PREÇO E CONTRATOS: dados da CCEE (carregue com python/ingestao_ccee.py)
-- =====================================================================

-- ---------------------------------------------------------------------
-- 13. CMO x PLD: quanto o preço de liquidação se afasta do custo marginal,
--     e em quantos meses o PLD ficou travado no piso?
--     O CMO sai dos modelos do ONS; o PLD é calculado pela CCEE com piso e
--     teto da ANEEL e, desde 2021, com o modelo horário (DESSEM). Por isso os
--     dois não batem nem quando o piso não atua.
-- Técnica: JOIN entre fontes diferentes + FILTER + CASE para o "spread"
-- ---------------------------------------------------------------------
SELECT EXTRACT(YEAR FROM mes)::int                       AS ano,
       id_subsistema,
       round(avg(cmo_medio_rs_mwh), 0)                   AS cmo_medio,
       round(avg(pld_rs_mwh), 0)                         AS pld_medio,
       round(avg(pld_rs_mwh - cmo_medio_rs_mwh), 0)      AS spread_pld_menos_cmo,
       count(*) FILTER (WHERE pld_no_piso)               AS meses_pld_no_piso,
       count(*) FILTER (WHERE cmo_medio_rs_mwh < pld_piso_rs_mwh) AS meses_cmo_abaixo_do_piso
FROM gold.preco_mensal
WHERE mes >= DATE '2017-01-01'
GROUP BY 1, 2
ORDER BY 1, 2;

-- 13b. Volatilidade: maior e menor PLD mensal de cada ano no SE
SELECT EXTRACT(YEAR FROM mes)::int AS ano,
       min(pld_rs_mwh)             AS pld_min,
       max(pld_rs_mwh)             AS pld_max,
       round(stddev(pld_rs_mwh), 0) AS desvio_padrao
FROM silver.pld_mensal
WHERE id_subsistema = 'SE'
GROUP BY 1
ORDER BY 1;


-- ---------------------------------------------------------------------
-- 14. CURTAILMENT A PLD: a pergunta 11 refeita com o preço que liquida o
--     mercado. Compara o valor ao CMO com o valor ao PLD no mesmo período.
-- Técnica: dois LEFT JOIN na mesma tabela fato + coalesce
-- ---------------------------------------------------------------------
SELECT EXTRACT(YEAR FROM c.mes)::int                                       AS ano,
       c.fonte,
       round(sum(c.corte_total_mwh) / 1000, 0)                             AS corte_gwh,
       round(sum(c.corte_total_mwh * m.cmo_medio_rs_mwh) / 1e6, 0)         AS valor_ao_cmo_rs_milhoes,
       round(sum(c.corte_total_mwh * p.pld_rs_mwh) / 1e6, 0)               AS valor_ao_pld_rs_milhoes,
       round(sum(c.corte_total_mwh * p.pld_rs_mwh)
             / nullif(sum(c.corte_total_mwh), 0), 0)                       AS pld_ponderado_rs_mwh
FROM silver.curtailment_mensal c
LEFT JOIN silver.cmo_mensal m USING (id_subsistema, mes)
LEFT JOIN silver.pld_mensal p USING (id_subsistema, mes)
WHERE p.pld_rs_mwh IS NOT NULL          -- sem PLD de 2021 nos dados (ver README)
GROUP BY 1, 2
ORDER BY 1, 2;


-- ---------------------------------------------------------------------
-- 15. GSF (APROXIMADO): as hidrelétricas geraram mais ou menos do que a
--     garantia física que venderam em contrato?
--     GSF < 1 = déficit no MRE: o gerador hídrico precisa comprar a diferença
--     no curto prazo, ao PLD. É o risco hidrológico em número.
--     Aproximação: geração hidráulica do ONS (inclui usinas fora do MRE)
--     dividida pela garantia física do MRE na CCEE. O GSF oficial é publicado
--     pela CCEE; use este para ver a tendência e a sazonalidade.
-- Técnica: agregação em dois níveis + janela para média de 12 meses
-- ---------------------------------------------------------------------
WITH sin AS (
    SELECT mes,
           sum(hidraulica_mwmed) AS hidraulica_mwmed,
           sum(gf_mre_mwmed)     AS gf_mre_mwmed
    FROM gold.gsf_aproximado
    GROUP BY mes
)
SELECT s.mes,
       round(s.hidraulica_mwmed / s.gf_mre_mwmed, 2)                   AS gsf_aprox,
       round(avg(s.hidraulica_mwmed / s.gf_mre_mwmed)
             OVER (ORDER BY s.mes ROWS BETWEEN 11 PRECEDING AND CURRENT ROW), 2) AS gsf_media_12m,
       p.pld_rs_mwh                                                    AS pld_se,
       -- exposição: energia que falta (MWmed) x horas do mês x PLD
       round(greatest(s.gf_mre_mwmed - s.hidraulica_mwmed, 0)
             * EXTRACT(DAY FROM s.mes + INTERVAL '1 month' - INTERVAL '1 day') * 24
             * p.pld_rs_mwh / 1e6, 0)                                  AS exposicao_aprox_rs_milhoes
FROM sin s
LEFT JOIN silver.pld_mensal p ON p.mes = s.mes AND p.id_subsistema = 'SE'
ORDER BY s.mes;


-- ---------------------------------------------------------------------
-- 16. CURVA FORWARD x PLD REALIZADO (modelo para quando houver dados)
--     Para cada mês de entrega, compara o preço negociado 1, 3 e 6 meses
--     antes com o PLD que de fato aconteceu. O erro mostra quanto o mercado
--     errou e em que direção: é a base de um estudo de risco de preço.
--     Só retorna linhas depois que data/curva_forward.csv for preenchido.
-- Técnica: DISTINCT ON para pegar a última cotação de cada antecedência
-- ---------------------------------------------------------------------
WITH cotacoes AS (
    SELECT f.*,
           (EXTRACT(YEAR FROM age(f.produto_mes, date_trunc('month', f.data_cotacao))) * 12
          + EXTRACT(MONTH FROM age(f.produto_mes, date_trunc('month', f.data_cotacao))))::int AS meses_antes
    FROM bronze.curva_forward f
    WHERE f.tipo_energia = 'CONV'
),
ultima AS (
    SELECT DISTINCT ON (submercado, produto_mes, meses_antes)
           submercado, produto_mes, meses_antes, preco_rs_mwh
    FROM cotacoes
    WHERE meses_antes IN (1, 3, 6)
    ORDER BY submercado, produto_mes, meses_antes, data_cotacao DESC
)
SELECT u.submercado, u.produto_mes, u.meses_antes,
       u.preco_rs_mwh                         AS forward,
       p.pld_rs_mwh                           AS pld_realizado,
       round(p.pld_rs_mwh - u.preco_rs_mwh, 2) AS erro_rs_mwh
FROM ultima u
JOIN silver.pld_mensal p ON p.id_subsistema = u.submercado AND p.mes = u.produto_mes
ORDER BY u.submercado, u.produto_mes, u.meses_antes;
