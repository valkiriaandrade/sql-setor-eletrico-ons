-- =====================================================================
-- Testes de qualidade de dados (data quality tests)
-- =====================================================================
-- Cada teste conta as linhas que QUEBRAM uma regra. Zero = passou.
-- Rode depois de 01 a 06:   \i tests/testes_qualidade.sql
-- O script python/testar.py roda este arquivo e falha se algum teste falhar
-- (é o que a automação do GitHub Actions usa).
-- =====================================================================

CREATE OR REPLACE VIEW gold.testes_qualidade AS
WITH t(teste, regra, falhas) AS (
    -- unicidade: uma linha por subsistema e mês
    SELECT 'painel_unico', 'uma linha por subsistema e mês no painel',
           (SELECT count(*) FROM (SELECT id_subsistema, mes FROM gold.painel_mensal
                                  GROUP BY 1, 2 HAVING count(*) > 1) d)
    UNION ALL
    SELECT 'pld_unico', 'um PLD por submercado e mês',
           (SELECT count(*) FROM (SELECT id_subsistema, mes FROM silver.pld_mensal
                                  GROUP BY 1, 2 HAVING count(*) > 1) d)
    -- faixas físicas
    UNION ALL
    -- Na primeira versão a regra era 0 a 100% e falhou: o próprio ONS publica
    -- EAR de 100,3% a 102,7% no Norte em mar-mai/2000. É do dado de origem
    -- (não erro do pipeline), então a tolerância ficou em 105%.
    SELECT 'ear_0_105', 'EAR entre 0% e 105%',
           (SELECT count(*) FROM gold.painel_mensal
            WHERE ear_pct_fim_mes < 0 OR ear_pct_fim_mes > 105)
    UNION ALL
    SELECT 'carga_positiva', 'carga mensal maior que zero',
           (SELECT count(*) FROM gold.painel_mensal WHERE carga_gwh <= 0)
    UNION ALL
    SELECT 'geracao_nao_negativa', 'geração por fonte não negativa',
           (SELECT count(*) FROM gold.painel_mensal
            WHERE least(hidraulica_gwh, termica_gwh, eolica_gwh, solar_gwh) < 0)
    UNION ALL
    SELECT 'corte_menor_que_possivel', 'corte não maior que geração + corte',
           (SELECT count(*) FROM silver.curtailment_mensal
            WHERE corte_total_mwh < 0 OR corte_total_mwh > geracao_mwh + corte_total_mwh + 1)
    -- regras de mercado
    UNION ALL
    SELECT 'pld_no_piso_ou_acima', 'PLD não abaixo do piso do ano (tolerância de 1%)',
           (SELECT count(*) FROM gold.preco_mensal
            WHERE pld_piso_rs_mwh IS NOT NULL AND pld_rs_mwh < pld_piso_rs_mwh * 0.99)
    UNION ALL
    SELECT 'pld_abaixo_teto_historico', 'PLD mensal abaixo de R$ 900/MWh',
           (SELECT count(*) FROM silver.pld_mensal WHERE pld_rs_mwh > 900)
    UNION ALL
    SELECT 'gsf_plausivel', 'GSF aproximado do SIN entre 0,4 e 1,4',
           (SELECT count(*) FROM (SELECT mes, sum(hidraulica_mwmed) / sum(gf_mre_mwmed) AS g
                                  FROM gold.gsf_aproximado GROUP BY mes) d
            WHERE g < 0.4 OR g > 1.4)
    -- completude
    UNION ALL
    SELECT 'meses_sem_buraco', 'sem mês faltando no painel do SE desde 2000',
           (SELECT count(*) FROM generate_series('2000-01-01'::date,
                    (SELECT max(mes) FROM gold.painel_mensal), '1 month') g(mes)
            WHERE NOT EXISTS (SELECT 1 FROM gold.painel_mensal p
                              WHERE p.id_subsistema = 'SE' AND p.mes = g.mes))
    UNION ALL
    SELECT 'portfolio_tres_carteiras', 'três carteiras em todo mês do portfólio',
           (SELECT count(*) FROM (SELECT mes FROM gold.portfolio_mensal
                                  GROUP BY mes HAVING count(*) <> 3) d)
    UNION ALL
    SELECT 'curva_ordenada', 'na curva de expectativa, úmido <= central <= seco',
           (SELECT count(*) FROM gold.curva_expectativa_atual
            WHERE NOT (pld_umido <= pld_central AND pld_central <= pld_seco))
)
SELECT teste, regra, falhas, CASE WHEN falhas = 0 THEN 'OK' ELSE 'FALHOU' END AS status
FROM t;

SELECT * FROM gold.testes_qualidade;
