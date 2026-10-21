# Tarefa 9.0: Rodada de validação no plano gratuito

## Visão geral

A prova de que a sistemática funciona, **no plano gratuito do crawl4ai** (decisão da dona, 20/10): uma rodada pela
skill, na rede da dona, de ponta a ponta até a planilha 1 — oferta do catálogo novo, leitura dos perfis reaproveitada,
leitura dos sites, triagem com concorrente, nota nova, planilha com as colunas do site — e, se a dona quiser, até as
mensagens, sem ativar nada. Mede as metas do PRD e as metas pré-registradas da nota, e escreve o que ficou abaixo.

<skills>
### Conformidade com skills

- `outbound-campaigns:campanha-conexoes` — a rodada roda **pela skill**.
- `verification-before-completion`.
</skills>

<requirements>
- Rodada nova com uma das 3 ofertas do catálogo, escolhida pela dona; idioma e teto perguntados pela skill.
- Plano gratuito: tempo e créditos medidos; a meta de ≤ 30 min registrada como **ressalva** se não fechar (ela depende
  do plano pago).
- Nenhuma mensagem enviada e nenhuma campanha ativada sem um "sim" explícito da dona, em separado.
- Metas do PRD (§ Objetivos) medidas com número; as metas da nota comparadas pessoa a pessoa com a rodada `e57624d3`.
- LGPD de encerramento: Markdown só no bucket privado, com prazo — **90 dias + no máximo um período do cron**
  (`ob_cx_site_poll`, 1 h): o kick chama a edge só para purgar mesmo sem rodada (M2 do review da 4.0, `044d`); planilhas
  purgadas; nada de página em log.
- Custo do aprofundamento contra a meta de US$ 0,05 medido em **leitura nova** (créditos de 0,5 por página — a página
  servida do arquivo do provedor custa metade e não conta como medida), com o pior caso (2 chamadas do Sonnet) — a meta
  não fechou com folga na 4.0 (`INTEGRACAO-site-4-0.md`, Dívidas do README) e as alavancas são decisão da dona.
</requirements>

### Herdado do review da 3.0 (registrado em 21/10 — [`03_task_review.md`](03_task_review.md), seção "Tratamento")

- **Custo da decisão da home × a meta de US$ 0,01** (m1/m2): medir de novo com `ob_cx_site_calls.tokens_*` (entrada,
  saída, raciocínio) — o número do review está no `INTEGRACAO-site-3-0.md` (releitura).
- **m8 — evidência que não sustenta o valor:** ler texto a texto uma amostra das decisões (país por depoimento de cliente,
  regulado por sigla, aviso legal) e registrar a taxa.
- **A sonda `ob-cx-probe-site`** foi apagada pela dona em 21/10 (m13 resolvido).

## Subtarefas

- [ ] 9.1 Conferir o terreno: créditos do mês, catálogo, rodadas abertas, cron do site.
- [ ] 9.2 Rodar a análise pela skill até a planilha 1, registrando cada "sim".
- [ ] 9.3 Medir as metas do PRD e as da nota; ler texto a texto uma amostra de decisões, resumos e justificativas.
- [ ] 9.4 Registro em `VALIDACAO-site.md`, com as ressalvas; achados que viram dívida no `README.md`.
- [ ] 9.5 Decidir com a dona: plano pago e o próximo passo (a edge da sonda já foi apagada em 21/10).

## Detalhes de implementação

`techspec.md` § "Abordagem de testes → Testes E2E" e § "Riscos conhecidos"; o modelo é a 9.0 de
`prd-campanha-conexoes` (`PILOTO-conexoes.md`).

## Critérios de sucesso

- ≥ 85% das empresas com site lido; 100% das afirmações com evidência; custo ≤ US$ 0,01 (home) e ≤ US$ 0,05
  (aprofundamento) por empresa.
- 0 pessoas cortadas por "não é bom alvo"; concorrentes cortados com o motivo.
- As metas da nota (≥ 70% dos decisores-alvo com nota ≥ 70; ≥ 90% dos sem decisão abaixo de 50; `nota_sem_lastro`
  ≤ 30%), ou a ressalva escrita com o número.

## Testes da tarefa

- [ ] Testes unitários — rerrodar as suítes das tarefas 1.0–8.0, do arquivo, com o md5 conferido em `query_logs`.
- [ ] Testes de integração — a rodada inteira na infraestrutura real.
- [ ] Testes E2E — a própria rodada pela skill.

## Arquivos relevantes

- `prd.md`, `techspec.md`, `sonda.md`, `../../PILOTO-conexoes.md` (o modelo)
- **Criados:** `VALIDACAO-site.md`
