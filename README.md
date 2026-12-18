# Setor elétrico em SQL: preço, risco e portfólio com dados do ONS, da CCEE e da EPE

Análise do Sistema Interligado Nacional em **PostgreSQL**, com dados abertos do ONS (2000 a 2026), da CCEE (PLD e garantia física) e da EPE (Plano Decenal 2035), mais um módulo de risco em **R**.
O projeto vai do dado bruto à decisão: ingestão em Python, modelagem em camadas (bronze, silver, gold), 25 perguntas de negócio em SQL, um estudo de risco e portfólio de geração, uma curva de expectativa do PLD, testes de qualidade de dados e atualização automática com GitHub Actions.

**Leia também:** [ANALISES.md](ANALISES.md) explica em detalhe as cinco análises principais (método, resultado, mecanismo físico e de mercado, limitações). O painel em Power BI construído sobre estes dados está em [dashboard-energia-powerbi](https://github.com/valkiriaandrade/dashboard-energia-powerbi).

## Em 30 segundos

- **Matriz**: eólica e solar já são 29,6% da geração do SIN (2025). A rampa da carga líquida no fim da tarde foi de 1,1 GW (2019) para 13,9 GW (2025).
- **Preço**: o PLD ficou 8 meses no piso em 2023 com CMO perto de zero. Em 2025 o PLD médio do Sudeste foi R$ 223/MWh.
- **Risco hidrológico**: o GSF aproximado caiu para 0,63 entre agosto e outubro de 2025, justamente com PLD acima de R$ 250.
- **Vento × água**: o fator de capacidade eólico do Nordeste tem correlação de −0,68 com o GSF. O vento sopra mais quando falta água, e uma carteira hídrica + eólica tem desvio mensal de R$ 2,6 mi contra R$ 4,6 mi das duas separadas.
- **Contratação**: para um parque eólico de 100 MW, vender ~40% da garantia física dá o melhor VaR 95% mensal; vender 100% sobe a média só 10% e derruba o VaR de R$ 2,6 mi para R$ 0,8 mi.
- **Curva de expectativa do PLD**: sem curva forward aberta, montei uma com dados públicos. De dez/2026 a nov/2027 o cenário central fica perto do piso (R$ 57-89/MWh) e o seco chega a R$ 267 em nov/2027. No teste contra 2022-2025 a faixa acertou 82% das vezes a 1-3 meses, mas a linha central não bateu a persistência (repetir o último PLD).

## Perguntas de negócio

| # | Pergunta | Por que importa para preços e estudos energéticos |
|---|----------|----------------------------------------------------|
| 1 | Quanto eólica e solar já representam da geração do SIN? | Expansão da oferta e mudança no perfil de risco hidrológico |
| 2 | Qual fonte mais cresceu em capacidade a cada ano? | Drivers de expansão (eólica, solar, térmica) |
| 3 | Como a carga cresce por subsistema? | Projeção de demanda e novas cargas |
| 4 | Como a solar mudou a curva de carga líquida (curva do pato)? | Atendimento à ponta, necessidade de flexibilidade e baterias (BESS) |
| 5 | Qual a relação entre armazenamento (EAR), afluência (ENA) e CMO? | Formação de preço de curto prazo |
| 6 | Quais foram os anos mais secos e quanto de térmica eles exigiram? | Risco hidrológico, despacho térmico e custo |
| 7 | Quanto de eólica e solar o ONS mandou cortar, onde e por quê? | Curtailment, receita de geradores e GSF |
| 8 | Em que mês cada subsistema tem a carga máxima? | Sazonalidade e critério de ponta |
| 9 | Qual a tendência da carga sem o efeito sazonal? | Separar tendência de sazonalidade |
| 10 | Com quanto de reservatório cada subsistema começou o 1º trimestre, ano a ano? | Ponto de partida do período úmido e risco hidrológico do ano |
| 11 | Quanto vale a energia cortada de eólicas e solares? | Impacto econômico-financeiro do curtailment nos ativos |
| 12 | Quantos MW e MWh de baterias achatariam o pico da carga líquida? | Inserção de BESS e critério de ponta |
| 13 | Quanto o PLD se afasta do CMO e quantos meses ficou no piso? | Formação do preço de liquidação e efeito das regras regulatórias |
| 14 | Quanto vale a energia cortada se usarmos o PLD em vez do CMO? | Valor do curtailment com o preço que liquida o mercado |
| 15 | As hidrelétricas geraram a garantia física que venderam (GSF)? | Risco hidrológico e exposição ao PLD dos geradores hídricos |
| 16 | Quanto a curva forward errou em relação ao PLD realizado? | Risco de preço em contratos (modelo pronto, depende de dados próprios) |
| 17 | Eólicas, solares e hídricas entregam a garantia física que lastreia os contratos? | Lastro, GSF e risco de entrega |
| 18 | A eólica do Nordeste compensa a seca das hidrelétricas? | Complementaridade e hedge natural no portfólio |
| 19 | Quanto um parque eólico de 100 MW fatura, e quanto perde com curtailment e submercado? | Modelagem econômico-financeira de ativos |
| 20 | Qual o VaR e o CVaR de três carteiras (só eólica, só hídrica, hídrica + eólica)? | Gestão de risco e diversificação |
| 21 | Quanto da garantia física vale a pena vender em contrato? | Estratégia de contratação (risco × retorno) |
| 22 | O que o Plano Decenal (PDE 2035) prevê de expansão por fonte? | Cenários de longo prazo, BESS e expansão |
| 23 | O VaR calculado com o passado teria acertado nos meses seguintes? (teste de Kupiec) | Validação de modelos de risco |
| 24 | Qual a curva de expectativa do PLD SE para os próximos 12 meses (úmido, central, seco)? | Curva de preços e cenários |
| 25 | Essa curva teria acertado no passado? Ganha da persistência? | Backtest e validação contra referência ingênua |

## Principais achados

- **Matriz**: eólica + solar saíram de 0% (2000) e 3,7% (2015) para **29,6% da geração do SIN em 2025**; a hidráulica caiu de 94% para 58%.
- **Expansão**: a liderança da capacidade adicionada passou da hidráulica (2016-2019, Belo Monte) para a eólica (2020-2023) e, desde 2024, para a solar centralizada (5,4 GW em 2024).
- **Curva do pato**: a rampa de carga líquida entre 16h e 19h passou de **1,1 GW (2019) para 13,9 GW (2025)** e 16,7 GW em 2026. Ao meio-dia a carga líquida já é menor que de madrugada.
- **Hidrologia × preço**: correlação de **−0,55** entre EAR do Sudeste e CMO. Com EAR abaixo de 30%, o CMO mediano foi R$ 335/MWh; acima de 70%, R$ 25/MWh.
- **Anos secos**: 2014 e 2021 (ENA ~72-74% da MLT) tiveram 24-25% de geração térmica. 2024 foi ainda mais seco (68% da MLT) e precisou só de 12% de térmica, porque eólica e solar cobriram a diferença.
- **Curtailment**: o corte de eólicas no Nordeste foi de 0,6% (2022) para **20% da energia possível em 2025**. Na solar, Nordeste e Sudeste passam de 25%. A maior parte é corte por razão energética (sobra de energia) e por confiabilidade elétrica.
- **Reservatório no início do ano**: o SE começou o Q1 abaixo de 30% em 10 dos 27 anos, 8 deles entre 2013 e 2022 (19% em 2015 e em 2021). Em 2014 o SE ainda perdeu 6,8 pontos durante o período úmido. Em 2026 o SIN começou com 45,7%.
- **Valor do curtailment**: valorizada pelo CMO do mês, a energia cortada em 2025 vale cerca de R$ 8,8 bilhões (R$ 5,9 bi só em eólicas do Nordeste). É uma ordem de grandeza do problema, não a perda de receita dos geradores.
- **Baterias**: com o perfil médio de 2025, cortar 10 GW do pico da carga líquida exigiria cerca de 42 GWh de baterias (4,2 h). Isso é menos da metade dos ~100 GWh por dia que foram cortados de eólicas e solares em 2025: a energia para carregar as baterias já existe e hoje é desperdiçada (falta ver em que horas o corte acontece).
- **PLD × CMO**: em 2023 o CMO ficou praticamente em zero o ano todo, mas o PLD não desceu de R$ 69/MWh (o piso): 8 meses travado no piso. Em 2022 foram 9 meses no piso e, em 2024, 5. Desde 2025 o PLD médio passa de R$ 170/MWh em todos os submercados e não tocou mais o piso no Sudeste e no Sul.
- **Curtailment a PLD**: refeita com o PLD, a energia cortada em 2025 vale cerca de R$ 7,7 bilhões (contra R$ 8,8 bi ao CMO). Em 2023, ao CMO o corte "valia" zero; ao PLD, R$ 260 milhões.
- **GSF aproximado**: de agosto a outubro de 2025 as hidrelétricas geraram só ~63% da garantia física do MRE, com PLD do Sudeste acima de R$ 250/MWh. Na média anual o GSF aproximado foi 0,84 (2023, out-dez), 0,88 (2024) e 0,83 (2025). O padrão se repete: acima de 1 no período úmido e bem abaixo no seco, quando o preço sobe.
- **Garantia física**: em 2025 as eólicas geraram 84% da garantia física somada (72% em 2026, até outubro) e as hídricas, 90%. Curtailment e hidrologia ruim aparecem aqui como falta de lastro.
- **Parque eólico de 100 MW no NE** (hipotético, vendendo 45 MWmed no SE a R$ 200/MWh): resultado de R$ 75 mi em 2024 e R$ 57 mi em 2025. Em 2025 o curtailment custou R$ 18 mi e a diferença de preço NE × SE, R$ 16 mi. O pior mês foi março de 2025: o vento estava normal, mas o PLD do Sudeste foi R$ 327 e o do Nordeste, R$ 59.
- **Risco das carteiras** (simulação histórica, 37 meses): a carteira hídrica + eólica tem o menor coeficiente de variação (0,14, contra 0,20 da hídrica e 0,40 da eólica). No bootstrap anual em R, o VaR 95% fica 7% abaixo da média na carteira combinada e 20% abaixo na eólica sozinha.
- **Backtest do VaR**: refazendo o VaR 95% mês a mês só com o passado, a carteira só eólica teve 5 exceções em 25 meses (esperado: 1,3) e o teste de Kupiec rejeita o VaR. O passado subestimou o risco eólico porque a janela de estimação não tinha nenhum mês com pouco vento e PLD alto ao mesmo tempo, combinação que apareceu no 1º trimestre de 2025 e de 2026 (em março de 2025, somada ao descolamento entre os preços do Sudeste e do Nordeste). As carteiras hídrica e mista passam no teste.
- **Curva de expectativa**: cada ponto de EAR do Sudeste a mais reduz o PLD em ~2,5% (regressão de 2017 a 2026). De 1 a 3 meses à frente, o PLD realizado caiu dentro da faixa úmido-seco em 82% dos casos de 2022 a 2025 (70% a 4-6 meses, 66% a 7-12). A linha central errou em média R$ 51/MWh, contra R$ 45 da persistência: repetir o último preço é uma referência difícil de bater, e a faixa é onde o modelo agrega.
- **PDE 2035**: o plano prevê +38 GW de geração distribuída, +24,5 GW de gás, +14,5 GW de eólica e 6,6 GW de baterias até 2035. São menos baterias do que os 10 GW que a pergunta 12 estima para cortar o pico de 2025.
- **Sazonalidade da carga**: Sul e Sudeste têm pico em fevereiro (ar-condicionado no verão); Norte em setembro e Nordeste em novembro (estação seca e quente).

## Arquitetura

```
ONS (bucket S3, CSV)        CCEE (API CKAN)            EPE (PDE 2035)
   │ ingestao_ons.py            │ ingestao_ccee.py          │ ingestao_epe.py
   └────────────────────────────┼───────────────────────────┘
        ▼
bronze  tabelas iguais ao arquivo de origem (balanço horário, ENA, EAR, CMO, capacidade, curtailment, PLD, garantia física)
        │  sql/02_silver.sql  (views: trim, tipos, nomes de fonte, agregação mensal)
        ▼
silver  dados limpos e padronizados por subsistema e mês
        │  sql/03_gold.sql  (views prontas para análise e para o Power BI)
        ▼
gold    matriz, curtailment, perfil horário, preço (CMO × PLD), GSF, cenários mensais, carteiras
        │  sql/04_analises.sql (0-16)   sql/05_risco_portfolio.sql (17-23)   sql/06_curva_expectativa.sql (24-25)
        ▼
respostas às perguntas de negócio  ──►  r/risco_portfolio.R (bootstrap, VaR e CVaR anuais)
        │  tests/testes_qualidade.sql (12 regras) + python/testar.py
        ▼
.github/workflows/atualizar_dados.yml: todo dia 5, recarrega tudo, testa e grava os CSVs
```

| Arquivo | O que faz |
|---------|-----------|
| `sql/01_schema.sql` | Cria os schemas e as tabelas bronze (DDL) |
| `python/ingestao_ons.py` | Pipeline de ingestão idempotente: rodar duas vezes não duplica |
| `python/ingestao_ccee.py` | Carrega PLD e garantia física da CCEE (e a curva forward, se houver) |
| `python/curtailment_ons.py` | Agrega os arquivos de restrição (meia hora, ~35 MB/mês) por usina e mês |
| `sql/02_silver.sql` | Limpeza e padronização (views) |
| `sql/03_gold.sql` | Tabelas analíticas (views) |
| `sql/04_analises.sql` | Perguntas 0 a 16, cada uma com a técnica de SQL usada |
| `sql/05_risco_portfolio.sql` | Perguntas 17 a 23: garantia física, modelo do parque eólico, risco e portfólio, PDE e backtest do VaR (teste de Kupiec) |
| `sql/06_curva_expectativa.sql` | Perguntas 24 e 25: função `gold.curva_expectativa(origem)` e backtest |
| `tests/testes_qualidade.sql` | 12 testes de qualidade (unicidade, faixas físicas, regras de mercado, completude) |
| `python/testar.py` | Roda os testes e falha se algum quebrar (usado na automação) |
| `.github/workflows/atualizar_dados.yml` | Atualização mensal automática no GitHub Actions |
| `data/curva_expectativa.csv` | Curva de expectativa atual (12 meses, úmido/central/seco) |
| `python/ingestao_epe.py` | Carrega o PDE 2035 (capacidade e geração por fonte) |
| `r/risco_portfolio.R` | Bootstrap do resultado anual das carteiras, VaR/CVaR e gráfico |
| `data/curtailment_mensal.csv` | Curtailment já agregado (usina × mês, 2021-10 em diante) |
| `data/ccee_pld_mensal.csv` | PLD médio mensal por submercado, 2001 a nov/2026 (falta 2021, ver cuidados) |
| `data/ccee_gf_mre_submercado.csv` | Garantia física sazonalizada do MRE por submercado, out/2023 em diante |
| `data/ccee_mre_mensal.csv` | Resumo mensal do MRE (garantia física, perdas, TEO), mai/2023 em diante |
| `data/ccee_gf_fonte.csv` | Garantia física por fonte (hidráulica, PCH/CGH, eólica, solar), out/2023 em diante |
| `data/epe_pde2035_*.csv` | PDE 2035: capacidade (GW) e geração (TWh) por fonte, 2025-2035 |
| `data/portfolio_mensal.csv` | Resultado mensal das carteiras, exportado de `gold.portfolio_mensal` para o R |
| `data/curva_forward.csv` | Só o cabeçalho: modelo para carregar uma curva forward própria |

Técnicas de SQL usadas: `GROUP BY`/`HAVING`, `JOIN`, `CASE`, `COALESCE`, `DATE_TRUNC`, CTE (`WITH`), window functions (`LAG`, `RANK`, `ROW_NUMBER`, soma acumulada, média móvel com `ROWS BETWEEN`), `FILTER`, `DISTINCT ON`, `corr()`, `percentile_cont`, `generate_series` para cenários `CROSS JOIN` com premissas, `CROSS JOIN LATERAL`, `regr_slope` e função SQL com parâmetro (`CREATE FUNCTION`).

Técnicas de risco: simulação histórica, VaR e CVaR 95%, coeficiente de variação, correlação entre fatores de risco, bootstrap (em R), fronteira risco × retorno do nível de contratação, backtest do VaR com teste de Kupiec e curva de cenários de preço com backtest contra a persistência.

## Como rodar (Windows)

Pré-requisitos: PostgreSQL 15+, Python 3.10+ e, para o passo 5, R 4.2+ com `ggplot2`.

```bat
:: 1. criar o banco (no psql ou no pgAdmin)
psql -U postgres -p 5432 -c "CREATE DATABASE ons;"

:: 2. criar as tabelas
psql -U postgres -p 5432 -d ons -f sql/01_schema.sql

:: 3. carregar os dados (a senha vem de variável de ambiente, nunca do código)
pip install -r requirements.txt
set PGPASSWORD=sua_senha
set PGPORT=5432
python python/ingestao_ons.py
python python/ingestao_ccee.py
python python/ingestao_epe.py

:: 4. criar as camadas e rodar as análises
psql -U postgres -p 5432 -d ons -f sql/02_silver.sql
psql -U postgres -p 5432 -d ons -f sql/03_gold.sql
psql -U postgres -p 5432 -d ons -f sql/04_analises.sql
psql -U postgres -p 5432 -d ons -f sql/05_risco_portfolio.sql
psql -U postgres -p 5432 -d ons -f sql/06_curva_expectativa.sql

:: testes de qualidade (todos devem dar OK)
python python/testar.py

:: 5. risco anual em R (pacote ggplot2)
Rscript r/risco_portfolio.R
```

Troque a porta se o seu PostgreSQL não usa a 5432. A carga completa (2000 a 2026) leva alguns minutos.

**Atualização automática.** No GitHub, o workflow `Atualizar dados` roda sozinho todo dia 5 (ou em Actions > Atualizar dados > Run workflow). Ele sobe um PostgreSQL temporário, baixa os dados, recria as camadas, roda os testes e só grava os CSVs se tudo passar. Se o portal da CCEE recusar a conexão, ele usa os CSVs que já estão no repositório.

## Cuidados com os dados

- **CMO não é PLD.** O CMO é o custo marginal calculado pelo modelo; o PLD tem piso e teto definidos pela ANEEL. Aqui uso o CMO semanal publicado pelo ONS.
- **Quebra de série em 2023.** A geração solar e a carga sobem de patamar em 2023, o que parece ser a inclusão da micro e minigeração distribuída (MMGD) nas séries do ONS. Comparações antes e depois de 2023 devem considerar isso.
- **Horário de verão.** De 2000 a 2018 falta 1 hora por ano no balanço horário (o dia em que o relógio adiantava). O Norte perde também 1 dia em 2014 e 2015.
- **Subsistema com espaço.** Em alguns arquivos o código vem como `'N '` ou `'NE '`; a camada silver aplica `trim()`.
- **Curtailment.** Usa a geração não realizada *apurada* pelo ONS, que existe desde out/2021 (eólica) e abr/2024 (solar). O percentual é corte ÷ (geração + corte).
- **PLD de 2021.** No portal da CCEE o arquivo de 2021 só existe para download, sem a API; por isso o CSV do repositório não tem esse ano. Baixe pelo portal se precisar.
- **Piso do PLD.** Os pisos de 2017 a 2025 estão em `silver.pld_limites`, conferidos com os próprios dados (o PLD mensal encosta neles). O de 2026 (R$ 57,31) é o publicado pela ANEEL em dez/2025.
- **CMO semanal × PLD horário.** Desde 2021 o PLD vem do modelo horário (DESSEM) e o CMO aqui é a média semanal do ONS. Os dois podem divergir muito num mês (ex.: Norte em 2026) mesmo sem piso ou teto.
- **GSF aproximado.** O numerador é a geração hidráulica do ONS, que inclui usinas fora do MRE; o GSF oficial é publicado pela CCEE. Serve para ver tendência e sazonalidade, não para liquidar contrato.
- **Carteiras hipotéticas.** As premissas (tamanho, garantia física, preço de contrato) estão em `gold.premissas_portfolio` e podem ser trocadas. Os cenários de preço, GSF, vento e corte são reais, mas são só 37 meses: a cauda (VaR, CVaR) tem poucas observações, e o MRE, o ressarcimento de cortes e encargos foram simplificados.
- **PDE × ONS.** O PDE separa geração centralizada, distribuída (MMGD) e autoprodução; a solar do ONS soma centralizada e MMGD desde 2023.
- **Curva de expectativa.** É um modelo estatístico simples (cenários hidrológicos do histórico + sensibilidade do PLD ao EAR), não a curva forward de mercado. Não considera carga, entrada de usinas nem mudança de regra, e usa o piso de 2026 para 2027.
- **EAR acima de 100%.** O ONS publica EAR de 100,3% a 102,7% no Norte em mar-mai/2000. O teste de qualidade aceita até 105% por isso.
- **Capacidade.** A expansão por ano considera só as unidades que ainda estão em operação.

## Próximos passos

- **Curva forward.** Não é dado aberto (vem da BBCE, da Dcide ou da mesa de cada empresa). A tabela `bronze.curva_forward` e a pergunta 16 já estão prontas: é só preencher `data/curva_forward.csv` com dados que você tenha direito de usar e rodar `ingestao_ccee.py`. Com ela, dá para comparar a curva de mercado com a curva de expectativa da pergunta 24 (prêmio de risco).
- **Carga do PDE.** O painel de dados abertos do PDE 2035 traz capacidade e geração, mas não a projeção mensal de carga; ela está nas Revisões Quadrimestrais da Carga (EPE/ONS/CCEE). Com ela dá para comparar carga projetada × verificada (pergunta 3).
- **Garantia física por usina.** O conjunto `mre_gf_modulada_usina` da CCEE traz a garantia física usina a usina; com ele o modelo da pergunta 19 pode usar um parque real.
- **Prêmio de risco e forward.** Com a curva forward, a pergunta 21 passa a usar o preço de mercado de cada mês em vez de um preço fixo de contrato.

## Fonte

Dados abertos do ONS (Operador Nacional do Sistema Elétrico): <https://dados.ons.org.br>.
Conjuntos: balanço de energia por subsistema (horário), ENA e EAR por subsistema (diário), CMO semanal, capacidade instalada de geração e restrição de operação por constrained-off de usinas eólicas e fotovoltaicas.
Dados abertos da CCEE (Câmara de Comercialização de Energia Elétrica): <https://dadosabertos.ccee.org.br>. Conjuntos: `pld_media_mensal`, `garantia_fisica_sazo_mre_submercado`, `mre_mensal` e `garantia_fisica_fonte`.
EPE (Empresa de Pesquisa Energética): Plano Decenal de Expansão de Energia 2035, painel de dados abertos: <https://www.epe.gov.br/pt/publicacoes-dados-abertos/dados-abertos/dados-abertos-do-painel-do-pde-2035>.
