-- =====================================================================
-- RISCO, PORTFÓLIO E PLANEJAMENTO
-- Depende de 01 a 03 e das cargas ingestao_ons.py, ingestao_ccee.py e
-- ingestao_epe.py. As carteiras são HIPOTÉTICAS (premissas em
-- gold.premissas_portfolio): mostram o método com cenários reais de preço,
-- hidrologia e vento, não avaliam um ativo de verdade.
-- =====================================================================


-- ---------------------------------------------------------------------
-- 17. GARANTIA FÍSICA x GERAÇÃO POR FONTE: eólicas, solares e hídricas
--     entregam a garantia física que lastreia os contratos?
--     Razão > 1: a fonte gerou mais que o lastro. Para a hídrica é o GSF
--     aproximado; para eólica e solar, o mesmo raciocínio sem o MRE.
-- Técnica: JOIN entre ONS e CCEE + CASE para escolher a coluna de cada fonte
-- ---------------------------------------------------------------------
WITH geracao AS (
    SELECT mes,
           hidraulica_gwh * 1000 / horas_com_dado AS hidraulica,
           eolica_gwh     * 1000 / horas_com_dado AS eolica,
           solar_gwh      * 1000 / horas_com_dado AS solar
    FROM silver.geracao_mensal
    WHERE id_subsistema = 'SIN'
)
SELECT EXTRACT(YEAR FROM g.mes)::int                       AS ano,
       f.fonte,
       round(avg(f.gf_mwmed), 0)                           AS garantia_fisica_mwmed,
       round(avg(CASE f.fonte WHEN 'Hidráulica' THEN g.hidraulica
                              WHEN 'Eólica'     THEN g.eolica
                              WHEN 'Solar'      THEN g.solar END), 0) AS geracao_mwmed,
       round(avg(CASE f.fonte WHEN 'Hidráulica' THEN g.hidraulica
                              WHEN 'Eólica'     THEN g.eolica
                              WHEN 'Solar'      THEN g.solar END / f.gf_mwmed), 2) AS geracao_sobre_gf
FROM silver.gf_fonte_mensal f
JOIN geracao g USING (mes)
WHERE f.fonte IN ('Hidráulica', 'Eólica', 'Solar')
GROUP BY 1, 2
ORDER BY 2, 1;
-- Cuidado: a solar do ONS inclui a geração distribuída desde 2023, que não
-- tem garantia física; por isso a razão da solar passa de 1 com folga.


-- ---------------------------------------------------------------------
-- 18. VENTO x ÁGUA: a eólica do Nordeste compensa a seca das hidrelétricas?
--     Correlação mensal entre o fator de capacidade eólico do NE, o GSF e o
--     PLD. Correlação negativa entre vento e GSF = hedge natural.
-- Técnica: corr() + agregação por mês do ano para ver a sazonalidade
-- ---------------------------------------------------------------------
SELECT round(corr(fc_potencial, gsf)::numeric, 2)    AS corr_vento_gsf,
       round(corr(fc_potencial, pld_se)::numeric, 2) AS corr_vento_pld_se,
       round(corr(gsf, pld_se)::numeric, 2)          AS corr_gsf_pld_se,
       count(*)                                      AS meses
FROM gold.cenarios_mensais;

-- 18b. Perfil médio por mês do ano (out/2023 em diante)
SELECT EXTRACT(MONTH FROM mes)::int  AS mes_do_ano,
       round(avg(fc_potencial), 2)   AS fc_eolica_ne,
       round(avg(gsf), 2)            AS gsf,
       round(avg(pld_se), 0)         AS pld_se
FROM gold.cenarios_mensais
GROUP BY 1
ORDER BY 1;


-- ---------------------------------------------------------------------
-- 19. MODELO ECONÔMICO-FINANCEIRO DE UM PARQUE EÓLICO (100 MW no NE)
--     Receita mês a mês: contrato no SE + liquidação no curto prazo.
--     Mostra quanto o curtailment e a diferença de preço NE x SE tiram da
--     receita. O ressarcimento de parte dos cortes (regra da ANEEL) não
--     entra: é o pior caso para o gerador.
-- Técnica: CTE com premissas + colunas derivadas passo a passo
-- ---------------------------------------------------------------------
WITH p AS (
    SELECT max(valor) FILTER (WHERE premissa = 'eolica_mw')       AS mw,
           max(valor) FILTER (WHERE premissa = 'venda_so_eolica') AS venda,
           max(valor) FILTER (WHERE premissa = 'preco_contrato')  AS preco
    FROM gold.premissas_portfolio
),
mes AS (
    SELECT c.mes, c.horas, c.pld_se, c.pld_ne, c.pct_corte,
           p.mw * c.fc_potencial                    AS potencial_mwmed,
           p.mw * c.fc_potencial * (1 - c.pct_corte) AS entregue_mwmed,
           p.venda, p.preco
    FROM gold.cenarios_mensais c CROSS JOIN p
)
SELECT EXTRACT(YEAR FROM mes)::int                                               AS ano,
       round(avg(entregue_mwmed), 1)                                             AS geracao_media_mwmed,
       round(sum(venda * horas * preco) / 1e6, 1)                                AS receita_contrato_rs_mi,
       round(sum((entregue_mwmed * pld_ne - venda * pld_se) * horas) / 1e6, 1)   AS liquidacao_rs_mi,
       round(sum((potencial_mwmed - entregue_mwmed) * horas * pld_ne) / 1e6, 1)  AS perda_curtailment_rs_mi,
       round(sum(entregue_mwmed * (pld_ne - pld_se) * horas) / 1e6, 1)           AS efeito_submercado_rs_mi,
       round(sum(venda * horas * preco
                 + (entregue_mwmed * pld_ne - venda * pld_se) * horas) / 1e6, 1) AS resultado_rs_mi
FROM mes
GROUP BY 1
ORDER BY 1;
-- 2023 e 2026 são anos parciais (out-dez/2023 e jan-out/2026).


-- ---------------------------------------------------------------------
-- 20. RISCO DA CARTEIRA: média, volatilidade, VaR e CVaR mensais
--     VaR 95% (simulação histórica) = o resultado que só é pior em 5% dos
--     meses. CVaR 95% = a média desses 5% piores meses. Com 37 meses a
--     cauda tem poucas observações: o script em R faz um bootstrap.
-- Técnica: percentile_cont (agregado ordenado) + JOIN de volta para filtrar a cauda
-- ---------------------------------------------------------------------
WITH v AS (
    SELECT carteira,
           percentile_cont(0.05) WITHIN GROUP (ORDER BY resultado_rs_mi) AS var95
    FROM gold.portfolio_mensal
    GROUP BY carteira
),
r AS (
    SELECT p.carteira, p.mes, p.resultado_rs_mi, v.var95
    FROM gold.portfolio_mensal p JOIN v USING (carteira)
)
SELECT carteira,
       round(avg(resultado_rs_mi), 2)                                         AS media_rs_mi,
       round(stddev(resultado_rs_mi), 2)                                      AS desvio_rs_mi,
       round(stddev(resultado_rs_mi) / avg(resultado_rs_mi), 2)               AS coef_variacao,
       round(max(var95)::numeric, 2)                                          AS var95_rs_mi,
       round(avg(resultado_rs_mi) FILTER (WHERE resultado_rs_mi <= var95), 2) AS cvar95_rs_mi,
       round(min(resultado_rs_mi), 2)                                         AS pior_mes_rs_mi
FROM r
GROUP BY carteira
ORDER BY coef_variacao;

-- 20b. Diversificação: o risco da carteira combinada é menor que a soma dos riscos
SELECT round(sum(desvio) FILTER (WHERE carteira <> 'Hídrica + eólica'), 2) AS soma_desvios_separados,
       round(max(desvio) FILTER (WHERE carteira =  'Hídrica + eólica'), 2) AS desvio_combinado
FROM (SELECT carteira, stddev(resultado_rs_mi) AS desvio
      FROM gold.portfolio_mensal GROUP BY carteira) t;


-- ---------------------------------------------------------------------
-- 21. QUANTO CONTRATAR? Para o parque eólico, testa vender de 0% a 120%
--     da garantia física e mede retorno e risco de cada nível.
--     Vender mais trava preço, mas expõe a comprar no curto prazo nos meses
--     de pouco vento. É a fronteira risco x retorno da comercialização.
-- Técnica: generate_series para os cenários de contratação + percentile_cont
-- ---------------------------------------------------------------------
WITH p AS (
    SELECT max(valor) FILTER (WHERE premissa = 'eolica_mw')       AS mw,
           max(valor) FILTER (WHERE premissa = 'eolica_gf_mwmed') AS gf,
           max(valor) FILTER (WHERE premissa = 'preco_contrato')  AS preco
    FROM gold.premissas_portfolio
),
niveis AS (SELECT generate_series(0, 120, 20) AS pct_gf),
sim AS (
    SELECT n.pct_gf, c.mes,
           (p.gf * n.pct_gf / 100.0 * p.preco
            + p.mw * c.fc_potencial * (1 - c.pct_corte) * c.pld_ne
            - p.gf * n.pct_gf / 100.0 * c.pld_se) * c.horas / 1e6 AS resultado_rs_mi
    FROM niveis n CROSS JOIN gold.cenarios_mensais c CROSS JOIN p
)
SELECT pct_gf                                                                  AS contratado_pct_gf,
       round(avg(resultado_rs_mi)::numeric, 2)                                 AS media_rs_mi,
       round(stddev(resultado_rs_mi)::numeric, 2)                              AS desvio_rs_mi,
       round(percentile_cont(0.05) WITHIN GROUP (ORDER BY resultado_rs_mi)::numeric, 2) AS var95_rs_mi,
       round(min(resultado_rs_mi)::numeric, 2)                                 AS pior_mes_rs_mi
FROM sim
GROUP BY pct_gf
ORDER BY pct_gf;


-- ---------------------------------------------------------------------
-- 22. PLANO DECENAL (PDE 2035) x O QUE JÁ EXISTE
--     Capacidade por fonte no ano-base do plano e em 2035, e quanto cresce.
--     Compare as baterias do PDE com a pergunta 12 (10 GW para cortar o pico).
-- Técnica: pivot com FILTER
-- ---------------------------------------------------------------------
SELECT fonte,
       max(capacidade_gw) FILTER (WHERE ano = 2025)  AS gw_2025,
       max(capacidade_gw) FILTER (WHERE ano = 2030)  AS gw_2030,
       max(capacidade_gw) FILTER (WHERE ano = 2035)  AS gw_2035,
       round(max(capacidade_gw) FILTER (WHERE ano = 2035)
           - max(capacidade_gw) FILTER (WHERE ano = 2025), 1) AS acrescimo_gw
FROM gold.pde_capacidade_fonte
GROUP BY fonte
HAVING max(capacidade_gw) FILTER (WHERE ano = 2035) > 0
ORDER BY acrescimo_gw DESC NULLS LAST;

-- 22b. Geração eólica e solar centralizada: o PDE para 2025 x o verificado pelo ONS
SELECT p.fonte,
       p.geracao_twh                                   AS pde_2025_twh,
       round(CASE p.fonte WHEN 'EÓLICA' THEN o.eolica ELSE o.solar END, 1) AS ons_2025_twh
FROM bronze.pde_geracao p
CROSS JOIN (SELECT sum(eolica_gwh) / 1000 AS eolica, sum(solar_gwh) / 1000 AS solar
            FROM silver.geracao_mensal
            WHERE id_subsistema = 'SIN' AND EXTRACT(YEAR FROM mes) = 2025) o
WHERE p.ano = 2025 AND p.segmento = 'Centralizada' AND p.fonte IN ('EÓLICA', 'SOLAR');
-- A solar do ONS soma a geração distribuída (MMGD); o PDE separa as duas.


-- ---------------------------------------------------------------------
-- Pergunta 23 · O VaR teria acertado? (backtest do VaR, teste de Kupiec)
-- A cada mês, o VaR 95% é calculado só com os meses anteriores (janela
-- crescente, mínimo de 12 meses). Depois conta quantas vezes o resultado
-- real ficou abaixo dele (exceções). Um VaR 95% bem calibrado erra em
-- cerca de 5% dos meses. O teste de Kupiec diz se a diferença entre as
-- exceções observadas e as esperadas é grande demais para ser acaso
-- (LR > 3,84 = rejeita o VaR, com 95% de confiança).
-- ---------------------------------------------------------------------
WITH var_movel AS (
    SELECT p.carteira, p.mes, p.resultado_rs_mi,
           v.var95, v.meses_usados
    FROM gold.portfolio_mensal p
    CROSS JOIN LATERAL (
        SELECT percentile_cont(0.05) WITHIN GROUP (ORDER BY q.resultado_rs_mi) AS var95,
               count(*) AS meses_usados
        FROM gold.portfolio_mensal q
        WHERE q.carteira = p.carteira AND q.mes < p.mes
    ) v
    WHERE v.meses_usados >= 12
),
contagem AS (
    SELECT carteira,
           count(*)                                       AS meses_testados,
           sum((resultado_rs_mi < var95)::int)            AS excecoes,
           round(0.05 * count(*), 1)                      AS excecoes_esperadas
    FROM var_movel
    GROUP BY carteira
)
SELECT carteira, meses_testados, excecoes, excecoes_esperadas,
       round((-2 * ( (meses_testados - excecoes) * ln(0.95) + excecoes * ln(0.05) )
              + 2 * ( CASE WHEN excecoes = 0 THEN 0
                           ELSE excecoes * ln(excecoes::numeric / meses_testados) END
                    + CASE WHEN excecoes = meses_testados THEN 0
                           ELSE (meses_testados - excecoes)
                                * ln(1 - excecoes::numeric / meses_testados) END ))::numeric, 2) AS lr_kupiec,
       CASE WHEN (-2 * ( (meses_testados - excecoes) * ln(0.95) + excecoes * ln(0.05) )
              + 2 * ( CASE WHEN excecoes = 0 THEN 0
                           ELSE excecoes * ln(excecoes::numeric / meses_testados) END
                    + CASE WHEN excecoes = meses_testados THEN 0
                           ELSE (meses_testados - excecoes)
                                * ln(1 - excecoes::numeric / meses_testados) END )) > 3.84
            THEN 'rejeita o VaR' ELSE 'não rejeita' END AS veredito
FROM contagem
ORDER BY carteira;
-- Com só ~25 meses testados o teste tem pouco poder: ele pega VaR muito
-- errado, mas não prova que o VaR está certo. Diga isso na entrevista.
