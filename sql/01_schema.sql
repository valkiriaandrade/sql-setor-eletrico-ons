-- =====================================================================
-- 01_schema.sql
-- Cria as camadas do banco (bronze, silver, gold) e as tabelas da
-- camada bronze, que recebem os dados do ONS do jeito que vêm.
-- Rodar uma vez, conectado ao banco "ons":  \i sql/01_schema.sql
-- =====================================================================

CREATE SCHEMA IF NOT EXISTS bronze;   -- dado bruto, igual à fonte
CREATE SCHEMA IF NOT EXISTS silver;   -- dado limpo e padronizado (views)
CREATE SCHEMA IF NOT EXISTS gold;     -- tabelas prontas para análise e BI (views)

-- Balanço de energia horário por subsistema (MWmed em cada hora)
-- Fonte: ONS, dataset balanco_energia_subsistema_ho (2000 em diante)
CREATE TABLE IF NOT EXISTS bronze.balanco_horario (
    id_subsistema      text,
    nom_subsistema     text,
    din_instante       timestamp,
    val_gerhidraulica  numeric,
    val_gertermica     numeric,
    val_gereolica      numeric,
    val_gersolar       numeric,
    val_carga          numeric,
    val_intercambio    numeric
);

-- Energia Natural Afluente diária por subsistema
-- Fonte: ONS, dataset ena_subsistema_di
CREATE TABLE IF NOT EXISTS bronze.ena_diaria (
    id_subsistema                         text,
    nom_subsistema                        text,
    ena_data                              date,
    ena_bruta_regiao_mwmed                numeric,
    ena_bruta_regiao_percentualmlt        numeric,
    ena_armazenavel_regiao_mwmed          numeric,
    ena_armazenavel_regiao_percentualmlt  numeric
);

-- Energia Armazenada diária por subsistema
-- Fonte: ONS, dataset ear_subsistema_di
CREATE TABLE IF NOT EXISTS bronze.ear_diaria (
    id_subsistema                    text,
    nom_subsistema                   text,
    ear_data                         date,
    ear_max_subsistema               numeric,
    ear_verif_subsistema_mwmes       numeric,
    ear_verif_subsistema_percentual  numeric
);

-- Custo Marginal de Operação semanal por subsistema (R$/MWh)
-- Fonte: ONS, dataset cmo_se (2005 em diante)
CREATE TABLE IF NOT EXISTS bronze.cmo_semanal (
    id_subsistema        text,
    nom_subsistema       text,
    din_instante         date,
    val_cmomediasemanal  numeric,
    val_cmoleve          numeric,
    val_cmomedia         numeric,
    val_cmopesada        numeric
);

-- Capacidade instalada por unidade geradora (cadastro)
-- Fonte: ONS, dataset capacidade-geracao
CREATE TABLE IF NOT EXISTS bronze.capacidade_geracao (
    id_subsistema           text,
    nom_subsistema          text,
    id_estado               text,
    nom_estado              text,
    nom_modalidadeoperacao  text,
    nom_agenteproprietario  text,
    nom_agenteoperador      text,
    nom_tipousina           text,
    nom_usina               text,
    ceg                     text,
    nom_unidadegeradora     text,
    cod_equipamento         text,
    num_unidadegeradora     text,
    nom_combustivel         text,
    dat_entradateste        date,
    dat_entradaoperacao     date,
    dat_desativacao         date,
    val_potenciaefetiva     numeric
);

-- Restrição de operação (constrained-off / curtailment) de eólicas e solares,
-- já agregada por usina e mês (o arquivo original é de meia em meia hora e
-- tem ~35 MB por mês; a agregação é feita por python/curtailment_ons.py).
-- Fonte: ONS, datasets restricao_coff_eolica_tm e restricao_coff_fotovoltaica_tm
CREATE TABLE IF NOT EXISTS bronze.curtailment_mensal (
    fonte                     text,     -- EOLICA ou FOTOVOLTAICA
    id_subsistema             text,
    id_estado                 text,
    nom_usina                 text,
    id_ons                    text,
    mes                       date,
    geracao_mwh               numeric,
    corte_total_mwh           numeric,  -- geração não realizada apurada pelo ONS
    corte_energetico_mwh      numeric,  -- razão ENE: sobra de energia no sistema
    corte_confiabilidade_mwh  numeric,  -- razão CNF: confiabilidade elétrica
    corte_eletrico_mwh        numeric   -- razão REL: indisponibilidade externa (rede)
);

-- ---------------------------------------------------------------------------
-- Dados da CCEE (Câmara de Comercialização de Energia Elétrica)
-- Portal: https://dadosabertos.ccee.org.br  (carga: python/ingestao_ccee.py)
-- As colunas ficam com o nome e o tipo da fonte (texto AAAAMM para o mês);
-- a conversão para data acontece na camada silver.
-- ---------------------------------------------------------------------------

-- PLD médio mensal por submercado (conjunto pld_media_mensal), R$/MWh
CREATE TABLE IF NOT EXISTS bronze.pld_mensal (
    mes_referencia  text,      -- AAAAMM
    submercado      text,      -- SUDESTE, SUL, NORDESTE, NORTE
    pld_media_mes   numeric
);

-- Garantia física sazonalizada das usinas do MRE por submercado
-- (conjunto garantia_fisica_sazo_mre_submercado, desde out/2023), MWmed
CREATE TABLE IF NOT EXISTS bronze.gf_mre_submercado (
    mes_referencia                  text,
    submercado                      text,
    garantia_fisica_sazo_mre_opcom  numeric
);

-- Resumo mensal do MRE (conjunto mre_mensal, desde mai/2023)
CREATE TABLE IF NOT EXISTS bronze.mre_mensal (
    mes_referencia                    text,
    garantia_fisica_sazonalizada_mre  numeric,  -- MWmed
    garantia_fisica_rede_basica       numeric,  -- MWmed, já descontadas as perdas
    fator_reducao_acumulado           numeric,  -- %
    custo_mre                         numeric   -- TEO, R$/MWh
);

-- Garantia física por fonte primária (CCEE, conjunto garantia_fisica_fonte,
-- desde out/2023), MWmed. Inclui eólicas e solares, que não estão no MRE.
CREATE TABLE IF NOT EXISTS bronze.gf_fonte (
    mes_referencia                     text,
    fonte_primaria                     text,
    garantia_fisica_centro_gravidade   numeric
);

-- Plano Decenal de Expansão de Energia 2035 (EPE, painel de dados abertos)
-- Capacidade instalada total por fonte (GW) e geração por fonte (TWh), 2025-2035
CREATE TABLE IF NOT EXISTS bronze.pde_capacidade (
    ano            int,
    fonte          text,
    capacidade_gw  numeric
);
CREATE TABLE IF NOT EXISTS bronze.pde_geracao (
    ano            int,
    segmento       text,      -- Centralizada, MMGD (geração distribuída) ou APE (autoprodução)
    fonte          text,
    geracao_twh    numeric
);

-- Curva forward (preço futuro de contratos). NÃO é dado aberto: vem de
-- plataformas pagas (BBCE, Dcide) ou da mesa de cada empresa. A tabela fica
-- pronta para receber um CSV próprio em data/curva_forward.csv (o arquivo
-- do repositório tem só o cabeçalho). Não publique dados licenciados.
CREATE TABLE IF NOT EXISTS bronze.curva_forward (
    data_cotacao   date,      -- dia em que o preço foi observado
    produto_mes    date,      -- primeiro dia do mês de entrega
    submercado     text,      -- SE, S, NE, N
    tipo_energia   text,      -- CONV, I5 (incentivada 50%) etc.
    preco_rs_mwh   numeric
);

-- Índices para as consultas por data ficarem rápidas
CREATE INDEX IF NOT EXISTS ix_balanco_data ON bronze.balanco_horario (din_instante);
CREATE INDEX IF NOT EXISTS ix_ena_data     ON bronze.ena_diaria (ena_data);
CREATE INDEX IF NOT EXISTS ix_ear_data     ON bronze.ear_diaria (ear_data);
