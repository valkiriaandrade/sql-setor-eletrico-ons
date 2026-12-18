# Cinco análises: do dado aberto à decisão

Este documento aprofunda as cinco análises do projeto que mais importam para quem trabalha com preços e estudos energéticos.
Cada uma segue o mesmo roteiro: a pergunta, o método (com o arquivo SQL onde está), o resultado, o mecanismo físico ou de mercado por trás do número, o que ele significa para uma decisão e as limitações.

O resumo e as instruções para rodar estão no [README](README.md). O painel em Power BI construído sobre estes dados está em [dashboard-energia-powerbi](https://github.com/valkiriaandrade/dashboard-energia-powerbi).

| # | Análise | Perguntas | Arquivo |
|---|---------|-----------|---------|
| 1 | Curva do pato, curtailment e baterias | 1, 4, 7, 11, 12, 14, 22 | `sql/04_analises.sql`, `sql/05_risco_portfolio.sql` |
| 2 | Hidrologia, preço e risco hidrológico | 5, 6, 13, 15 | `sql/04_analises.sql` |
| 3 | Vento × água: o hedge natural | 18, 20 | `sql/05_risco_portfolio.sql` |
| 4 | Quanto contratar e se o VaR merece confiança | 19, 21, 23 | `sql/05_risco_portfolio.sql`, `r/risco_portfolio.R` |
| 5 | Curva de expectativa do PLD contra a persistência | 24, 25 | `sql/06_curva_expectativa.sql` |

---

## 1. Curva do pato, curtailment e baterias

**Pergunta.** O que a expansão de eólicas e solares está fazendo com a operação do sistema e com a receita de quem gera?

**Método.** A carga líquida (carga − solar − eólica) vem do balanço horário do ONS e é calculada por ano e hora do dia. A rampa é a diferença entre 19h e 16h. O curtailment usa a geração não realizada apurada pelo ONS, agregada de meia em meia hora para usina × mês (`python/curtailment_ons.py`). Ele é valorizado pelo CMO e pelo PLD do mês do submercado da usina.

**Resultado.**
- Eólica e solar foram de 3,7% (2015) para **29,6% da geração do SIN em 2025**.
- A rampa da carga líquida entre 16h e 19h foi de **1,1 GW (2019) para 13,9 GW (2025)** e 16,7 GW em 2026. Ao meio-dia a carga líquida já é menor que de madrugada.
- O corte de eólicas no Nordeste foi de **0,6% (2022) para 20% da energia possível (2025)**. Na solar, Nordeste e Sudeste passam de 25%.
- A energia cortada em 2025 vale **~R$ 7,7 bilhões ao PLD** (R$ 8,8 bi ao CMO).
- Achatar 10 GW do pico da carga líquida exigiria **~42 GWh de baterias** (4,2 h). Isso é menos da metade dos ~100 GWh por dia cortados de eólicas e solares em 2025.
- O PDE 2035 prevê 6,6 GW de baterias até 2035, menos que os 10 GW desta estimativa.

**Por que acontece.** A solar concentra a produção ao meio-dia e some no fim da tarde, justamente quando a carga residencial sobe. Isso cria dois problemas opostos no mesmo dia:
- sobra de energia no meio do dia, que leva o ONS a cortar por razão energética ou por limite de transmissão (confiabilidade elétrica);
- falta de flexibilidade na rampa do fim da tarde, que precisa ser coberta por hidrelétricas e térmicas.

**O que significa.**
- Para o gerador eólico ou solar, o corte é perda direta de receita e de lastro: em 2025 as eólicas entregaram 84% da garantia física somada.
- Para quem forma preço, o perfil horário passa a importar, porque o PLD é horário desde 2021.
- Para quem planeja expansão, o caso de baterias e de usinas híbridas está nos dados: a energia para carregar já existe e hoje é desperdiçada.

**Limitações.**
- O valor do curtailment é uma ordem de grandeza do problema, não a perda contábil dos geradores: há ressarcimento de parte dos cortes e contratos com regras próprias.
- A conta das baterias usa o perfil médio. Falta cruzar com as horas em que o corte acontece.
- A partir de 2023 a solar do ONS inclui a geração distribuída (quebra de série).

---

## 2. Hidrologia, preço e risco hidrológico

**Pergunta.** Quanto o armazenamento dos reservatórios explica o preço, e quando as hidrelétricas deixam de entregar o que venderam?

**Método.**
- Correlação (`corr()`) entre a EAR do fim do mês do Sudeste e o CMO médio do mês.
- CMO mediano por faixa de EAR (`percentile_cont` com `CASE`).
- Comparação mês a mês entre CMO (ONS) e PLD (CCEE), com o piso regulatório de cada ano em `silver.pld_limites`.
- GSF aproximado: geração hidráulica do ONS ÷ garantia física do MRE publicada pela CCEE.

**Resultado.**
- Correlação de **−0,55** entre a EAR do Sudeste e o CMO. Com EAR abaixo de 30%, o CMO mediano foi **R$ 335/MWh**; acima de 70%, **R$ 25/MWh** (13 vezes menos).
- 2014 e 2021 (ENA de 72-74% da MLT) precisaram de 24-25% de geração térmica. 2024 foi mais seco (68% da MLT) e precisou de só 12%: eólica e solar cobriram a diferença.
- Em 2023 o CMO ficou praticamente em zero o ano todo, mas o PLD **ficou 8 meses no piso de R$ 69/MWh**. Foram 9 meses no piso em 2022 e 5 em 2024.
- O GSF aproximado caiu para **0,63 entre agosto e outubro de 2025, com o PLD do Sudeste acima de R$ 250/MWh**. A média anual foi 0,88 em 2024 e 0,83 em 2025.

**Por que acontece.** No despacho por ordem de custo, a água guardada tem um valor de oportunidade. Com reservatório baixo, o modelo poupa água e despacha térmicas caras, e o custo marginal sobe. O PLD nasce desse custo, mas tem piso e teto definidos pela ANEEL. Por isso, em anos de muita água, o preço de mercado não acompanha o custo até zero.

O GSF fecha o ciclo. No período seco as hidrelétricas geram abaixo da garantia física e precisam comprar a diferença no curto prazo, justamente quando o PLD está alto.

**O que significa.** O risco hidrológico de um gerador hídrico não é só "gerar pouco". É gerar pouco **e** repor a energia a preço alto, ao mesmo tempo. O GSF sazonal (acima de 1 no úmido, bem abaixo no seco) mostra quando esse risco se concentra. É isso que orienta a sazonalização de contratos e a compra de proteção.

**Limitações.**
- A correlação não isola carga, térmica e intercâmbio.
- O CMO usado é a média semanal do ONS, e o PLD vem do modelo horário desde 2021.
- O GSF aqui é aproximado: a geração do ONS inclui usinas fora do MRE. O oficial é o da CCEE.
- Falta o PLD de 2021, que não está na API da CCEE.

---

## 3. Vento × água: o hedge natural

**Pergunta.** A eólica do Nordeste compensa a seca das hidrelétricas?

**Método.** São três carteiras hipotéticas, com contrato entregue no Sudeste a R$ 200/MWh (premissas em `gold.premissas_portfolio`):
- só eólica: 100 MW no Nordeste, com 45 MWmed de garantia física;
- só hídrica: 100 MWmed de garantia física no MRE;
- as duas juntas.

Cada mês de out/2023 a out/2026 usa os cenários reais de PLD do Sudeste e do Nordeste, GSF, fator de capacidade eólico e corte. O resultado do mês é a receita do contrato mais a liquidação da diferença:

```
resultado = venda × horas × preço do contrato + (geração − venda) × horas × PLD do submercado
```

**Resultado.**
- A correlação entre o fator de capacidade eólico do Nordeste e o GSF é **−0,68**.
- O desvio padrão mensal da carteira combinada é **R$ 2,56 mi**, contra **R$ 4,57 mi** somando os desvios das duas usinas separadas: 44% menos risco.
- O coeficiente de variação cai para **0,14**, contra 0,20 da hídrica sozinha e 0,40 da eólica sozinha.

**Por que acontece.** É meteorologia antes de ser finanças. O período seco do Sudeste e do Centro-Oeste, onde está a maior parte dos reservatórios, vai de maio a novembro. No mesmo período os ventos alísios ficam mais fortes e constantes no Nordeste: é a chamada safra dos ventos, de julho a novembro, quando a Alta Subtropical do Atlântico Sul se intensifica e a Zona de Convergência Intertropical está mais ao norte.

Na conta do risco de uma carteira entra um termo de correlação:

```
σ²(carteira) = σ²(eólica) + σ²(hídrica) + 2 · ρ · σ(eólica) · σ(hídrica)
```

Com ρ negativo, esse termo subtrai. Por isso juntar as duas fontes reduz o risco mais do que a simples soma faria supor.

**O que significa.** Uma geradora com hídricas e eólicas no Nordeste tem um hedge natural: a própria composição dos ativos reduz a volatilidade do resultado sem custo de derivativo. Com o mesmo apetite de risco, ela pode contratar mais energia.

**Limitações.**
- São 37 meses: correlação e desvio padrão de amostra curta mudam com novos dados.
- A eólica gera no Nordeste e o contrato é no Sudeste. Em março de 2025 o PLD foi R$ 327 no Sudeste e R$ 59 no Nordeste, e esse risco de submercado pode anular parte do hedge.
- O MRE, o ressarcimento de cortes e os encargos foram simplificados.

---

## 4. Quanto contratar, e se o VaR merece confiança

**Pergunta.** Qual parcela da garantia física vale a pena vender em contrato, e o modelo de risco usado para responder isso acerta fora da amostra?

**Método.**
- **VaR 95%** por simulação histórica: o resultado mensal que só é pior em 5% dos meses.
- **CVaR 95%**: a média dos meses abaixo do VaR.
- Calculados em SQL e, para o resultado anual, com bootstrap em R (`r/risco_portfolio.R`).
- Níveis de contratação de 0% a 120% da garantia física (`generate_series(0, 120, 20)` em `CROSS JOIN` com os cenários).
- **Backtest do VaR**: o VaR é refeito mês a mês só com o passado, e as exceções (mês real abaixo do VaR previsto) são contadas e testadas com o **teste de Kupiec**.

**Resultado.**
- Parque eólico de 100 MW (vendendo 45 MWmed): resultado de R$ 75 mi em 2024 e R$ 57 mi em 2025. Em 2025 o curtailment custou R$ 18 mi e a diferença de preço Nordeste × Sudeste, R$ 16 mi.
- Vender **~40% da garantia física** dá o melhor VaR 95% mensal. Vender 100% sobe a média só 10% e derruba o VaR de **R$ 2,6 mi para R$ 0,8 mi**.
- No bootstrap anual, o VaR 95% fica 7% abaixo da média na carteira combinada e 20% abaixo na eólica sozinha.
- No backtest, a carteira só eólica teve **5 exceções em 25 meses, quando o esperado era 1,3**. O teste de Kupiec rejeita o VaR. As carteiras hídrica e mista passam.

**Por que acontece.** Quem vende tudo o que pode gerar fica "vendido" no mercado de curto prazo nos meses de pouco vento: precisa comprar a diferença ao PLD do Sudeste, que pode estar alto. Contratar menos deixa parte da energia exposta ao preço, o que reduz a média, mas protege a cauda.

O VaR eólico falhou porque a janela de estimação não tinha nenhum mês com pouco vento e PLD alto ao mesmo tempo. Essa combinação apareceu no primeiro trimestre de 2025 e de 2026, e em março de 2025 veio somada ao descolamento entre os preços do Sudeste e do Nordeste. O passado subestimou a cauda.

**O que significa.**
- Contratar mais não é sempre mais seguro. Existe um nível de contratação que equilibra risco e retorno, e ele depende da correlação entre volume e preço.
- Um VaR só deve orientar decisão depois de testado fora da amostra. Aqui o teste mostrou onde o modelo falha e por quê.

**Limitações.**
- 37 meses deixam a cauda com poucas observações: o VaR mensal é ilustrativo, não um número para decisão.
- O preço de contrato é fixo. Com uma curva forward, cada mês teria o seu preço de mercado.

---

## 5. Curva de expectativa do PLD contra a persistência

**Pergunta.** Sem acesso à curva forward de mercado, dá para montar uma curva de expectativa do PLD do Sudeste para os próximos 12 meses com dados abertos? E ela teria acertado no passado?

**Método.** A função `gold.curva_expectativa(origem)` funciona em três passos e usa só dados até a data de origem (sem olhar o futuro):
1. **Hidrologia.** A EAR do Sudeste parte do valor da origem e anda como andou em cada ano do histórico a partir do mesmo mês. Cada ano vira um cenário.
2. **Sensibilidade do preço.** Uma regressão de ln(PLD) contra a EAR (`regr_slope`, de 2017 até a origem) diz quanto o preço muda por ponto de armazenamento: cerca de −2,5% por ponto.
3. **Ruído.** Os desvios históricos dessa relação no mesmo horizonte entram na simulação, para a faixa não ficar estreita demais.

Os percentis P10, P50 e P90 viram os cenários úmido, central e seco, limitados ao piso do ano e ao teto estrutural. O backtest refaz a curva a partir de cada mês de 2022 a 2025 e compara com o PLD realizado. A referência é a **persistência**: repetir o último PLD conhecido.

**Resultado.**
- De dez/2026 a nov/2027, o cenário central fica perto do piso (R$ 57-89/MWh) e o seco chega a R$ 267/MWh em nov/2027.
- O PLD realizado caiu dentro da faixa úmido-seco em **82% dos casos de 1 a 3 meses à frente**, 70% de 4 a 6 meses e 66% de 7 a 12 meses.
- A linha central errou em média **R$ 51/MWh, contra R$ 45 da persistência**.

**Por que acontece.** O PLD tem muita inércia: o reservatório não muda de um mês para o outro, e o preço também não. Na meteorologia a persistência é a referência mínima de qualquer previsão de curto prazo. Ganhar dela exige informação que o modelo não tem, como carga, entrada de usinas, despacho térmico e mudança de regra.

**O que significa.** A curva vale como **faixa de risco, não como previsão pontual**. A persistência dá um número sem dizer quanto ele pode errar. A faixa diz quanto o preço pode subir num cenário seco, e com que frequência isso aconteceu. Apresentar a linha central como previsão seria vender uma precisão que o backtest não confirma.

**Limitações.**
- É um modelo estatístico simples, não um modelo de despacho como NEWAVE e DECOMP. Não considera carga, expansão nem mudança de regra.
- Usa o piso de 2026 para 2027.
- O próximo passo natural é compará-la com a curva forward de mercado (BBCE), para medir o prêmio de risco embutido no preço negociado.

---

## Como os números são garantidos

Três práticas sustentam os resultados acima:
- **Ingestão idempotente.** Rodar a carga duas vezes não duplica dados: cada ano é apagado e recarregado.
- **12 testes de qualidade** (`tests/testes_qualidade.sql`). Eles cobrem:
  - unicidade: uma linha por subsistema e mês;
  - faixas físicas: EAR entre 0% e 105%, GSF entre 0,4 e 1,4;
  - regras de mercado: PLD não abaixo do piso;
  - completude: nenhum mês faltando desde 2000;
  - coerência: na curva, úmido ≤ central ≤ seco.
- **Atualização automática.** Todo dia 5, o GitHub Actions recarrega os dados, recria as camadas, roda os testes e só grava os CSVs se tudo passar.
