# Tarefa 1.0: Classificação de bounce e base de eventos

**Status:** concluída — 06/11/2026

## Visão geral

Criar a régua única que diz o que cada bounce é (**inválido por endereço inexistente**, **inválido por domínio
morto**, **bloqueio do destinatário** ou **outro**) e a consulta-base que liga cada bounce do Resend à campanha,
à caixa de envio e ao domínio do destinatário. Conta Resend (3.0), bounce por campanha (3.0) e supressão (4.0)
usam as duas peças. Nada é postado e nada muda no envio nesta tarefa. Cobre RF-05 e prepara RF-01, RF-06 e RF-11.

<skills>
### Conformidade com skills

- `outbound-campaigns:motor-outbound-base`: `references/contrato-motor.md` (`email_outbox`, `ob_enrollments`).
- `supabase-postgres-best-practices`: função `immutable`, custo da junção, índices existentes.
- Agente `.claude/agents/task-reviewer.md`: review ao fim.
</skills>

<requirements>
- `ob_bounce_categoria(p_type, p_subtype, p_diag)` é `immutable` e devolve exatamente um de
  `invalido_inexistente`, `invalido_dominio`, `bloqueio` ou `outro`. Regras: `contexto-e-decisoes.md` → "Tipos de
  bounce".
  - `Permanent` → `invalido_inexistente`.
  - `Transient` com expiração do Resend + DNS ou conexão → `invalido_dominio`.
  - Filtro, política, `5.7.x` ou `ContentRejected` → `bloqueio`.
  - Qualquer outra coisa → `outro`.
- `ob_email_bounces(p_desde, p_ate)` devolve os `email.bounced` do intervalo com categoria, domínio do
  destinatário em minúsculas, `campaign_id` e caixa de envio. Bounce sem `email_outbox` correspondente (fora do
  motor) volta com `campaign_id` nulo: conta para a conta Resend, não para campanha.
- Lê o `payload` nos dois formatos que existem (`data.bounce.*` e `bounce.*`).
- Custo: 7 dias de bounces em menos de 500 ms (medido em 05/11: 346 ms para a junção).
- Grant só para `service_role`, como as demais funções do detector.
</requirements>

## Subtarefas

- [x] 1.1 Extrair do banco a tabela de casos: os diagnósticos distintos de 90 dias com contagem, mascarando
  e-mails, como nas consultas de `contexto-e-decisoes.md`. — 1.866 bounces, 700 textos distintos, agrupados em
  famílias (e-mail → `<email>`, domínio → `<dom>`); a tabela está no cabeçalho de `motor/alertas_01_bounce_categoria.sql`.
- [~] 1.2 Escrever `ob_bounce_categoria` e conferir a cobertura: fração `outro` dos 90 dias abaixo de 10%. Se
  passar disso, revisar as regras antes de seguir. — função escrita; a fração final é **12,35%** (231 de 1.871),
  acima do teto. A 1ª versão deu 10,07%, e a regra 6 (Transient 5.1.1/5.1.10 → `invalido_inexistente`) baixou
  para 9,53%. O review (A1) mostrou que a expiração 5.4.3xx do Exchange do destinatário não é domínio morto
  (domínio vivo, com entregas antes e depois), e ela voltou para `outro` (+53). Por decisão do orquestrador, não
  foi criada regra para baixar o número: 143 dos 231 são roteamento do Exchange do destinatário (hop count 90 +
  5.4.3xx 53), transitórios por natureza. Revisões e motivos no cabeçalho do `.sql`.
- [x] 1.3 Escrever `ob_email_bounces` e medir o custo para 7 e 30 dias. — 7 dias: 10,5–19,0 ms a quente,
  400,6 ms a frio; 30 dias: 42,4–46,5 ms a quente, 1,32 s a frio (frio medido na v1; a consulta é a mesma na
  v2). Janela nula ou invertida dá erro 22023 (review B4).
- [x] 1.4 Publicar via `apply_migration` e espelhar em `motor/alertas_01_bounce_categoria.sql`. — v1
  `20261106031804` (`statements` `7a2b4f90…`), substituída pela v2 `20261106035837`
  (`alertas_01b_bounce_categoria_ajustes`, `statements[1]` md5 `1fe281214d45f8641449ac6faecef7fa` = trecho
  aplicado do espelho). `prosrc` no ar: `ob_bounce_categoria` `0b00db0a56c8a528cb9c69caf87857cb`,
  `ob_email_bounces` `5ad0a0cb04f6196bcb24e85cf41ecbdd`; grants `{postgres, service_role}`.
- [x] 1.5 Suíte `motor/alertas_01_bounce_categoria.test.sql`. — 79/79 pelo envelope que roda os bytes salvos
  (md5 do arquivo `b553aa88188a56124e7aa8dc211cde97`); 10 mutantes, todos mortos por asserções próprias.

## Detalhes de implementação

Ver `techspec.md` → "Visão dos componentes" (linhas `ob_bounce_categoria` e `ob_email_bounces`) e "Riscos
conhecidos" (deriva do texto de diagnóstico). Junção: `email_outbox.resend_email_id =
email_events.provider_message_id` (índice único em `email_outbox`; índice `(event_type, created_at)` em
`email_events`).

## Critérios de sucesso

- [x] Os 20 diagnósticos mais frequentes de 30 dias classificados como no `contexto-e-decisoes.md`, um por um. —
  22 casos (os empatados no 20º lugar entram), C01–C22 da suíte. O "Hop count exceeded" fica em `outro`, como a
  tabela do contexto diz (o número dela o somava a domínio; ver o item seguinte). Duas exceções revistas no
  review: 5.4.317 (C13) e 5.4.315 (C22) são `outro`, não domínio morto (achado A1).
- [x] A reclassificação dos 30 dias reproduz a ordem de grandeza do diagnóstico (≈188 / 315 / 175 / 37), com
  diferença explicada linha a linha. — mesma janela (06/10 21h → 05/11 21h UTC): 190 / 254 / 181 / 89. As
  diferenças (+3 da regra 6; 41 hop count e 20 5.4.3xx fora de domínio; 6 "blocked" em bloqueio; 1 de borda)
  fecham as contas uma a uma; tabela no cabeçalho do `.sql`. 30 dias corridos: 194 / 258 / 183 / 90; 90 dias:
  604 / 532 / 504 / 231.
- [x] `ob_email_bounces(now()-'7 days')` abaixo de 500 ms; nenhuma linha com categoria nula. — ver 1.3; zero
  nulas em 90 dias (D05). A T01 da suíte mede a quente; o frio (401 ms) não é forçável na suíte e está
  registrado no cabeçalho do `.sql`.
- [x] Nenhuma escrita em tabela viva. — a migração só cria as duas funções; a suíte e os ensaios terminam em
  `raise` e, conferido depois, não deixaram nenhuma linha de fixture.

## Testes da tarefa

- [x] Testes unitários: uma asserção por caso da tabela (≥ 20), mais nulo, texto vazio, `Undetermined` e
  `MailboxFull`. — 50 (C01–C22, E01–E28).
- [x] Testes de integração: fixture com um envio do motor e um envio de fora do motor, ambos com bounce. Conferir
  campanha, domínio e categoria, e a contagem bater com uma consulta direta independente. — I01–I15, J01–J03 e
  D01–D05 (a D04 resolve a campanha por subconsulta escalar, sem a junção da função). O formato antigo do
  payload (`bounce.*` na raiz, diagnóstico em texto) só existe na fixture: hoje todas as linhas de
  `email.bounced` usam `data.bounce.*`. A I15 depende do diagnóstico em texto (mutante M7).
- [x] Testes E2E: não se aplica (sem saída para o Discord nesta tarefa). — conferido: a tarefa não criou cron,
  edge nem chamada ao Discord.

## Arquivos relevantes

- `motor/tasks/prd-alertas-acionaveis/contexto-e-decisoes.md`
- novos: `motor/alertas_01_bounce_categoria.sql`, `motor/alertas_01_bounce_categoria.test.sql`
- banco: `email_events`, `email_outbox`, `ob_enrollments`
