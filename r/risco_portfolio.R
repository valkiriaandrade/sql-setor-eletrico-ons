# ---------------------------------------------------------------------------
# Risco das carteiras em R: bootstrap do resultado anual, VaR e CVaR
#
# Entrada: data/portfolio_mensal.csv, exportado da view gold.portfolio_mensal:
#   psql -U postgres -p 5433 -d ons -c "\copy (SELECT mes, carteira,
#     receita_contrato_rs_mi, liquidacao_rs_mi, resultado_rs_mi
#     FROM gold.portfolio_mensal ORDER BY carteira, mes)
#     TO 'data/portfolio_mensal.csv' WITH (FORMAT csv, HEADER true, DELIMITER ';')"
#
# Por que bootstrap? São só 37 meses observados (out/2023 a out/2026). Para
# estimar a cauda do resultado de um ANO, sorteamos 12 meses com reposição,
# 10 mil vezes, mantendo juntos os valores das três carteiras no mesmo mês
# (assim a correlação entre vento, água e preço é preservada).
#
# Uso (na pasta do projeto):  Rscript r/risco_portfolio.R
# Pacote: ggplot2  ->  install.packages("ggplot2")
# ---------------------------------------------------------------------------
library(ggplot2)

dados <- read.csv2("data/portfolio_mensal.csv", dec = ".", stringsAsFactors = FALSE, fileEncoding = "UTF-8")
dados$mes <- as.Date(dados$mes)

# uma coluna por carteira, uma linha por mês
largo <- reshape(dados[, c("mes", "carteira", "resultado_rs_mi")],
                 idvar = "mes", timevar = "carteira", direction = "wide")
names(largo) <- sub("resultado_rs_mi.", "", names(largo), fixed = TRUE)
carteiras <- setdiff(names(largo), "mes")

set.seed(42)
n_sim <- 10000
sorteios <- matrix(sample(nrow(largo), 12 * n_sim, replace = TRUE), nrow = n_sim)

anual <- do.call(rbind, lapply(carteiras, function(cart) {
  x <- largo[[cart]]
  data.frame(carteira = cart, resultado_anual = rowSums(matrix(x[sorteios], nrow = n_sim)))
}))

# VaR 95%: percentil 5 do resultado anual; CVaR 95%: média abaixo dele
resumo <- do.call(rbind, lapply(split(anual, anual$carteira), function(d) {
  var95 <- quantile(d$resultado_anual, 0.05)
  data.frame(
    carteira       = d$carteira[1],
    media_rs_mi    = round(mean(d$resultado_anual), 1),
    desvio_rs_mi   = round(sd(d$resultado_anual), 1),
    var95_rs_mi    = round(unname(var95), 1),
    cvar95_rs_mi   = round(mean(d$resultado_anual[d$resultado_anual <= var95]), 1),
    perda_var_pct  = round(100 * (mean(d$resultado_anual) - unname(var95)) / mean(d$resultado_anual), 1)
  )
}))
print(resumo, row.names = FALSE)
write.csv2(resumo, "data/risco_anual_bootstrap.csv", row.names = FALSE, fileEncoding = "UTF-8")

# Correlação mensal entre as carteiras (diversificação)
print(round(cor(largo[, carteiras]), 2))

# Gráfico: distribuição do resultado anual de cada carteira, com o VaR 95%
cores <- c("Hídrica + eólica" = "#0E5E78", "Só hídrica" = "#7FA7B5", "Só eólica" = "#2E9E6B")
g <- ggplot(anual, aes(x = resultado_anual, fill = carteira)) +
  geom_density(alpha = 0.55, colour = NA) +
  geom_vline(data = resumo, aes(xintercept = var95_rs_mi, colour = carteira),
             linetype = "dashed", show.legend = FALSE) +
  scale_fill_manual(values = cores) + scale_colour_manual(values = cores) +
  labs(title = "Resultado anual simulado por carteira (bootstrap de 10 mil anos)",
       subtitle = "Linhas tracejadas: VaR 95% (o resultado só fica abaixo disso em 5% dos anos)",
       x = "Resultado anual (R$ milhões)", y = NULL, fill = NULL,
       caption = "Cenários mensais reais de out/2023 a out/2026 (ONS e CCEE); carteiras hipotéticas.") +
  theme_minimal(base_size = 12) +
  theme(legend.position = "bottom", axis.text.y = element_blank(), panel.grid.minor = element_blank())
dir.create("img", showWarnings = FALSE)
ggsave("img/risco_portfolio.png", g, width = 9, height = 5.5, dpi = 120, bg = "white")
cat("Gráfico salvo em img/risco_portfolio.png\n")
