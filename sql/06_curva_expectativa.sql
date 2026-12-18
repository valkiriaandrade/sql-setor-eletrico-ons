-- =====================================================================
-- 06 · Curva de expectativa do PLD com dados abertos
-- =====================================================================
-- A curva forward de mercado (BBCE, Dcide) não é dado aberto. Este script
-- monta uma curva de EXPECTATIVA própria para o PLD do Sudeste nos 12 meses
-- seguintes, com a mesma ideia (bem simplificada) dos modelos oficiais, que
-- simulam o sistema com as afluências do histórico:
--
--   1. Hidrologia: o armazenamento (EAR) do SE parte do valor do mês de
--      origem e anda como andou em cada ano do histórico a partir do mesmo
--      mês do calendário. Cada ano (2000 em diante) vira um cenário.
--   2. Sensibilidade do preço: uma regressão de ln(PLD) contra o EAR
--      (2017 até a origem) diz quanto o PLD muda por ponto de EAR.
--      O PLD simulado parte do PLD do mês de origem e se move com o EAR.
--   3. Ruído de preço: o PLD também muda por outros motivos (carga, térmica,
--      regra). Somamos os desvios históricos dessa relação no mesmo
--      horizonte, para a faixa não ficar estreita demais.
--
-- Resultado: P10, P50 e P90 do PLD por mês = cenários úmido, central e seco,
-- limitados ao piso do ano e ao teto estrutural de 2026 (R$ 785,27).
-- Sem olhar o futuro: na função, só entram dados até a origem.
--
-- Rode depois de 01 a 03:  \i sql/06_curva_expectativa.sql
-- =====================================================================

-- Base mensal: EAR do fim do mês e PLD do Sudeste
CREATE OR REPLACE VIEW gold.base_expectativa AS
SELECT p.mes,
       p.ear_pct_fim_mes AS ear_se,
       l.pld_rs_mwh      AS pld_se
FROM gold.painel_mensal p
LEFT JOIN silver.pld_mensal l
       ON l.id_subsistema = p.id_subsistema AND l.mes = p.mes
WHERE p.id_subsistema = 'SE' AND p.ear_pct_fim_mes IS NOT NULL;

-- Função: curva para uma data de origem (último mês conhecido)
CREATE OR REPLACE FUNCTION gold.curva_expectativa(origem date)
RETURNS TABLE (
    mes_alvo     date,
    horizonte    int,
    simulacoes   int,
    ear_p10      numeric,
    ear_p50      numeric,
    ear_p90      numeric,
    pld_umido    numeric,   -- P10 do PLD
    pld_central  numeric,   -- P50
    pld_seco     numeric    -- P90
)
LANGUAGE sql STABLE AS $$
WITH b AS (
    SELECT * FROM gold.base_expectativa
),
o AS (
    SELECT ear_se AS ear0, pld_se AS pld0 FROM b WHERE mes = origem
),
hist AS (
    SELECT * FROM b
    WHERE mes >= '2017-01-01' AND mes <= origem AND pld_se IS NOT NULL
),
-- 2. sensibilidade: inclinação de ln(PLD) contra o EAR
k AS (
    SELECT regr_slope(ln(pld_se), ear_se) AS k FROM hist
),
-- 1. cenários hidrológicos: variação do EAR em cada ano do histórico
partida AS (
    SELECT mes AS mes_ini, ear_se AS ear_ini
    FROM b
    WHERE extract(month FROM mes) = extract(month FROM origem)
      AND mes + interval '12 months' <= origem          -- só anos completos antes da origem
),
cenario AS (
    SELECT h, least(100, greatest(0, o.ear0 + (f.ear_se - p.ear_ini))) AS ear_sim
    FROM partida p
    CROSS JOIN generate_series(1, 12) AS h
    JOIN b f ON f.mes = (p.mes_ini + make_interval(months => h))::date
    CROSS JOIN o
),
-- 3. ruído: o que o EAR não explicou na variação do PLD em h meses
ruido AS (
    SELECT h, ln(t1.pld_se / t0.pld_se) - k.k * (t1.ear_se - t0.ear_se) AS r
    FROM hist t0
    CROSS JOIN generate_series(1, 12) AS h
    JOIN hist t1 ON t1.mes = (t0.mes + make_interval(months => h))::date
    CROSS JOIN k
),
piso AS (
    SELECT pld_piso_rs_mwh AS piso
    FROM silver.pld_limites
    WHERE ano <= extract(year FROM origem)
    ORDER BY ano DESC LIMIT 1
),
sim AS (
    SELECT c.h, c.ear_sim,
           least(785.27, greatest((SELECT piso FROM piso),
                 o.pld0 * exp(k.k * (c.ear_sim - o.ear0) + r.r))) AS pld_sim
    FROM cenario c
    JOIN ruido r USING (h)
    CROSS JOIN o CROSS JOIN k
)
SELECT (origem + make_interval(months => h))::date,
       h,
       count(*)::int,
       round(percentile_cont(0.1) WITHIN GROUP (ORDER BY ear_sim)::numeric, 1),
       round(percentile_cont(0.5) WITHIN GROUP (ORDER BY ear_sim)::numeric, 1),
       round(percentile_cont(0.9) WITHIN GROUP (ORDER BY ear_sim)::numeric, 1),
       round(percentile_cont(0.1) WITHIN GROUP (ORDER BY pld_sim)::numeric, 2),
       round(percentile_cont(0.5) WITHIN GROUP (ORDER BY pld_sim)::numeric, 2),
       round(percentile_cont(0.9) WITHIN GROUP (ORDER BY pld_sim)::numeric, 2)
FROM sim
GROUP BY h
ORDER BY h
$$;

-- Curva atual: origem = último mês com EAR e PLD
CREATE OR REPLACE VIEW gold.curva_expectativa_atual AS
SELECT (SELECT max(mes) FROM gold.base_expectativa WHERE pld_se IS NOT NULL) AS origem, c.*
FROM gold.curva_expectativa((SELECT max(mes) FROM gold.base_expectativa WHERE pld_se IS NOT NULL)) c;


-- ---------------------------------------------------------------------
-- Pergunta 24 · Qual é a curva de expectativa do PLD SE para os próximos
-- 12 meses?
-- ---------------------------------------------------------------------
SELECT origem, mes_alvo, horizonte, ear_p50,
       pld_umido, pld_central, pld_seco
FROM gold.curva_expectativa_atual;

-- Por trimestre, como a curva forward costuma ser cotada
SELECT date_trunc('quarter', mes_alvo)::date AS trimestre,
       round(avg(pld_umido), 0)   AS pld_umido,
       round(avg(pld_central), 0) AS pld_central,
       round(avg(pld_seco), 0)    AS pld_seco
FROM gold.curva_expectativa_atual
GROUP BY 1 ORDER BY 1;


-- ---------------------------------------------------------------------
-- Pergunta 25 · A curva acertaria no passado? (backtest)
-- Refaz a curva em cada mês de origem de 2022 a 2025, como se estivesse
-- naquele mês, e compara com o PLD que aconteceu. Referência ingênua:
-- persistência (o PLD do próximo ano igual ao do mês de origem).
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW gold.backtest_expectativa AS
SELECT o.mes AS origem, c.mes_alvo, c.horizonte,
       c.pld_umido, c.pld_central, c.pld_seco,
       o.pld_se AS pld_persistencia,
       r.pld_se AS pld_realizado
FROM gold.base_expectativa o
CROSS JOIN LATERAL gold.curva_expectativa(o.mes) c
JOIN gold.base_expectativa r ON r.mes = c.mes_alvo
WHERE o.mes BETWEEN '2022-01-01' AND '2025-11-01'
  AND o.pld_se IS NOT NULL AND r.pld_se IS NOT NULL;

SELECT CASE WHEN horizonte <= 3 THEN '1 a 3 meses'
            WHEN horizonte <= 6 THEN '4 a 6 meses'
            ELSE '7 a 12 meses' END                             AS antecedencia,
       count(*)                                                 AS previsoes,
       round(avg(abs(pld_central - pld_realizado)), 0)          AS erro_medio_curva,
       round(avg(abs(pld_persistencia - pld_realizado)), 0)     AS erro_medio_persistencia,
       round(100.0 * avg((pld_realizado BETWEEN pld_umido AND pld_seco)::int), 0) AS pct_dentro_faixa
FROM gold.backtest_expectativa
GROUP BY 1 ORDER BY 1;
