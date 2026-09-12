# Tarefa 10.0: Testes E2E integrados e go-live

## Visão geral

Fechar a feature com o **E2E de sistema** — o roteiro conversacional pela skill `/engajamento` (**criar → resumo → ativar → status → editar → parar**) rodando em **dry-run**, validando os textos pt-BR, as confirmações (RF-16) e o **ledger** ao final — e executar o **checklist de go-live** (segredos, cron, contas, ativação controlada). Como a superfície é o plugin (terminal, não web), **Playwright não se aplica**; o E2E é o roteiro do plugin + verificação de banco.

> **Duas correções de premissa (2026-09-09, tarefa 3.0):**
> **(a)** o passo "desfazer" saiu do roteiro — o RF-11 está fora do escopo do v1 (`prd.md` § *Fora do escopo*); no lugar dele, testar que o **pedido** de desfazer é recusado com clareza e devolve a lista de remoção manual.
> **(b)** **não existe conta Unipile de sandbox** — as 13 `li_senders` são perfis reais em uso no outbound ao vivo. Qualquer passo que saia de dry-run usa conta real, com autorização explícita, e **a reação resultante é irreversível** (tem de ser removida à mão depois).

<skills>
### Conformidade com skills

- **`outbound-campaigns:motor-outbound-base`** — smoke-tests, `ALERTAS-MOTOR-RUNBOOK.md`, padrão de go-live "tudo desligado → ativar controlado".
- **`outbound-campaigns:status-campanha-outbound`** — leitura do status para validar o E2E.
- **`testing-boss`** / **`vitest`** — orquestração dos testes e asserts sobre o ledger.
- **`supabase`** — dry-run em branch, agendamento do cron, Vault/Edge Secret no go-live.
</skills>

<requirements>
- **E2E conversacional (RF-16, RF-17):** roteiro `/engajamento` em dry-run cobrindo criar→resumo→ativar→status→editar→parar; assertar os textos pt-BR e as confirmações explícitas; ao final, o **ledger** reflete o esperado (reações `reacted`; **nenhuma** linha `undone`; nenhuma ação após "parar").
- **Recusa de desfazer:** pedir "desfazer" no roteiro → a skill responde que a remoção automática não existe e lista as publicações curtidas; **nada** muda no ledger.
- **Cenário de dados realista:** 2 contas, ~5 leads (um sem posts, um de empresa bloqueada, um que já respondeu) — os suprimidos não recebem target; o "sem posts" vira no-op sem erro (RF-09, RF-15).
- **Validação de tetos e janela** com relógio fixo, integrando `ob_eng_tick` (6.0) ponta a ponta.
- **Alertas:** verificar que ciclo de vida (iniciar/parar/encerrar) emite embed e que saúde/erro abre→recupera (mock do webhook) — integra 8.0.
- **Checklist de go-live:** copiar `LI_PUSH_SECRET` do Vault → **Edge Secret**; confirmar `UNIPILE_API_KEY`/`UNIPILE_DSN`/`OPENROUTER_API_KEY` (são **Edge Secrets**, não Vault); ativar `daily_react_cap` nas contas; **agendar o cron escalonado**; ativar 1 rotina piloto controlada e observar saúde antes de escalar. **Como a reação é irreversível**, a piloto começa com o menor teto possível e poucos leads.
- **Métricas do PRD conferíveis** via `ob_eng_health`/`ob_eng_status`: % de leads com ≥1 engajamento, taxa de falha < 5%, ações dentro do teto/janela, parada efetiva, 100% das reações rastreadas com `post_id`.

</requirements>

## Subtarefas

- [x] 10.1 Montar o cenário sintético (2 contas, ~5 leads com os casos de borda) em branch/sandbox. — *no próprio banco, dentro de uma transação que aborta (`014`), como as suítes 2.0–9.0; um branch não teria os dados, os crons nem as edges, e tem custo. Dois leads normais, um sem posts, um de empresa bloqueada real, um que já respondeu, e uma sexta pessoa que entra por edição.*
- [x] 10.2 Rodar o roteiro conversacional `/engajamento` em dry-run e assertar textos/confirmações + ledger. — *metade de máquina contra campanha, contas e leads **reais** (`015`, **16/16**: passos 3–13, 15, 17 e 18; o 16 coberto sinteticamente pela 013 e pela 011) e o texto da skill (`013 .unit`, **49/49**). **A conversa humana foi feita em 2026-09-11** pelo time com a skill publicada: criou a rotina `Engagement Networking - Rodrigo - Set/26` e parou antes do "sim" — ela segue parada, sem pessoas, e nada foi para o registro.*
- [x] 10.3 Validar tetos/janela/encerramento integrando `ob_eng_tick` com relógio fixo. — *`014`, blocos 5, 6 e 10: fora da janela nada sai; simulado = real; 1 por pessoa por dia; conta no teto adia e sai no ciclo seguinte; reserva = reações; fim da duração encerra antes de reagir.*
- [x] 10.4 Validar alertas (ciclo de vida + saúde/erro) com webhook mockado. — *`014` blocos 3, 9 e 10 (eventos de ciclo de vida enfileirados, `edited` só na auditoria, `eng_account_down` abre → não repete → recupera, `eng_error` agregado com o payload real da edge) + `ob-engine-alert.unit.test.mjs` com webhook mockado (**32/32**).*
- [x] 10.5 Conferir as métricas do PRD via `ob_eng_health`/`ob_eng_status`. — *`014` bloco 7 (cobertura ≥ 90%, falha < 5%, teto, 100% rastreado, lista de remoção igual ao ledger) e as consultas para uma rotina real na seção 5 do `GO-LIVE.md`.*
- [x] 10.6 Executar o checklist de go-live e ativar a rotina piloto controlada. — *checklist **verde e com evidência** (`GO-LIVE.md` §1) e bloqueios fechados (§2: B1 PR #5, B2 conversa feita, B3 edge de sonda apagada, B4 curtida de teste mantida no ar por decisão da Karime). **Piloto ativa desde 2026-09-11 04:35 UTC** (Rodrigo Gardin, 5 pessoas da ICP3, 3 dias, 1 reação por pessoa, teto da conta baixado para 5), com simulação idêntica à aprovada e sem avisos; a rotina que o Rodrigo criou na mesma conta fica pausada. O **resultado** (reações dentro do teto e da janela, 0 contas bloqueadas) é acompanhamento operacional até 2026-09-14 pelos critérios do §3.4.*

## Detalhes de implementação

Ver `techspec.md` § "Abordagem de testes → integração/E2E", § "Sequenciamento" (item 8) e § "Dependências técnicas" (segredos/contas/cron). Seguir `../../../../../v2/implementacoes/smoke-tests.md` e o padrão de go-live "tudo desligado → ativar controlado". **Não reproduzir a implementação.**

## Critérios de sucesso

- O roteiro E2E passa em dry-run: textos pt-BR e confirmações corretos; ledger consistente (`reacted` registradas, nada após parar, **nenhuma** linha `undone`).
- Leads suprimidos não recebem target; "sem posts" é no-op sem erro; tetos e janela respeitados (bate com as metas do PRD).
- Alertas de ciclo de vida e de saúde/erro funcionam (mock), sem spam por reação.
- Checklist de go-live concluído; rotina piloto ativa dentro do teto/janela, **0 contas bloqueadas**.
- Métricas do PRD observáveis: ≥90% dos leads-alvo com ≥1 engajamento na janela; falha < 5%.

## Testes da tarefa

- [x] **Testes unitários** — n/a (agrega os das tarefas anteriores). As três suítes Node foram reexecutadas: varredura **60/60** (+1 no review: o `pickPosts` com backfill, que fixa o fixture da 014), alertas **32/32**, texto da skill **49/49**.
- [x] **Testes de integração** — **todas** as suítes SQL de 2.0 a 9.0 reexecutadas **a partir dos arquivos**, no banco e sem resíduo: 001 **68/68**, 004_005 **61/61**, 006_007 **36/36**, 008 **72/72**, 009 **77/77**, 010 **12/12**, 011 **93/93**, 012 **60/60**, 013 **31/31**. Duas estavam quebradas e foram corrigidas: a 001 abortava desde o CHECK `urn:li:` da 4.0, e a 012 dava 59/60 porque o review da 8.0 mudou um texto (contratos #109 e #110). Arquivo = banco conferido nas 18 funções (#111). Depois do review, a 001 foi reexecutada do arquivo: **68/68**, agora com as asserções 47–52 conferindo o **nome** da constraint (a 52 passava pela constraint errada) e a 67 conferindo o default da coluna em vez de "80 em todas as contas".
- [x] **Testes E2E** — `014_e2e_engajamento.test.sql` **45/45** (a cadeia inteira, com o ledger escrito a partir do corpo que o tick enfileirou) e `015_roteiro_dados_reais.test.sql` **16/16** (o roteiro contra dados reais). A **conversa humana** do roteiro foi feita pelo time em 2026-09-11 (10.2). (Playwright reservado para eventual painel web futuro — **não se aplica** aqui.)

## Resultado da execução (2026-09-11)

- **Nenhum defeito de produto** apareceu no E2E nem no roteiro com dados reais. Os achados foram de **teste** (duas suítes que o schema e o review tinham ultrapassado) e de **publicação** (a skill não chega ao time).
- **Bloqueios para o time usar** (`GO-LIVE.md`, seção 2): **todos fechados em 2026-09-11** — B1 plugin publicado (PR #5; falta cada máquina atualizar) · B2 conversa humana feita · B3 edge de sonda apagada · B4 curtida de teste mantida no ar por decisão da Karime.
- **Review (`10_task_review.md`, MUDANÇAS SOLICITADAS):** os 5 maiores e os 12 menores foram tratados. Nenhum era defeito de produto: fixture que a edge real não produziria (M1, 014 com backfill 1), asserção passando pela constraint errada (M2) ou por estado de dado (M3), e duas consultas do `GO-LIVE.md` que dariam falso positivo (M4, janela sem a cauda do `pg_net`) ou falso negativo (M5, pausa manual sem evento). Placares reexecutados dos arquivos: 001 **68/68**, 014 **45/45**, 015 **16/16**, varredura **60/60**.
- **Registro:** contratos #108–#115 e a tabela de placares no `../../README.md`.

## Arquivos relevantes

- `../../../../../v2/implementacoes/smoke-tests.md` — base do roteiro de validação.
- `techspec.md` § "Abordagem de testes" / "Dependências técnicas" / "Sequenciamento".
- Depende de **todas** as tarefas anteriores (1.0–9.0).
- Supabase `nearsmart`: `ob_eng_*`, `ob_eng_health`, `li_senders`, cron escalonado, Vault/Edge Secrets.
