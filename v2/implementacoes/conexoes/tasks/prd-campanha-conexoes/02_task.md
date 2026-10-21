# Tarefa 2.0: `ob-cx-list` — a rede de 1º grau em `ob_cx_network`

## Visão geral

A primeira chamada externa da feature: a edge `ob-cx-list` lê a rede de 1º grau da conta conectada pela Unipile e
grava em `ob_cx_network` + `ob_cx_round_items`, avançando a rodada de `criada` para `listada`.

É a tarefa mais barata e a mais "de pé": o caminho já foi medido na prova do RF-33 (811 conexões, 3 páginas, ~4 s,
`cursor` esgotado em `null`) e o endpoint já é usado em produção pela edge `unipile-accept-reconcile`. **Listar não
gera visita de perfil e não consome cota da conta** — é essa condição que permite varrer a rede inteira (RF-05/06).

Fecha com um gesto manual: apagar a sonda `ob-probe-conexoes`, que só existia para a prova.

<skills>
### Conformidade com skills

- **`supabase`** — `deploy_edge_function`, `execute_sql`, `query_logs`.
- **`outbound-campaigns:motor-outbound-base`** — `contrato-motor.md` (`li_senders`, contas e mercados).
- **`supabase-postgres-best-practices`** — a RPC escritora (upsert idempotente, `search_path` fixo).
</skills>

<requirements>
- **Contrato da edge:** `POST` + `x-li-secret`, corpo `{action:"list", round_id}`, resposta
  `{paginas, itens, novos, cursor_esgotado}`. `verify_jwt=false` e **falha fechada no header, antes de qualquer
  chamada externa** (provado na sonda: segredo errado → 401 sem tocar a Unipile).
- **Paginação pelo `cursor` até vir `null`** — **nunca** por divisão de total. Medido: `limit=50` devolveu 49,
  `limit=500` devolveu 480. `limit` é pedido, não promessa.
- **Mapear só os campos que a lista realmente devolve** (prova do RF-33): `first_name`, `last_name`, `headline`,
  `public_identifier`, `public_profile_url`, `created_at`, `member_id`, `member_urn`, `connection_urn`. **Não existe
  campo de empresa, cargo ou experiência na lista** — qualquer lógica que precise de empresa pertence à 3.0.
- **`created_at` é a data em que a conexão foi aceita** — guardar como "conectados desde", material honesto e de graça
  para o copy da 6.0.
- **Nenhum pré-filtro por `headline`:** ela vem preenchida em 100% dos casos medidos, mas o mínimo foi **1 caractere**.
  Filtrar por ela descartaria gente por não ter escrito nada no perfil.
- **Idempotência:** relistar a mesma rede **não duplica** `ob_cx_network` nem `ob_cx_round_items`, e não reabre item
  que a revisão removeu. Um único escritor em plpgsql (upsert por `public_identifier`), chamado pela edge.
- **Lista vazia é falha** (`rede_vazia`), nunca "essa conta não tem conexões": é a mesma armadilha do `201` com zero
  linha. Erros distintos e nomeados: `secret_ausente` (configuração) × `secret_lookup_failed`/`http_429`
  (transitório) × `chave_recusada` (401/403) × `conta_desconectada` (conta em `CREDENTIALS` ⇒ **reconectar, nunca
  recriar**).
- **Nenhuma leitura de perfil aqui.** A fronteira da feature: listar pela sessão, ler perfil **nunca** pela sessão.
- **Retomada (RF-03):** a edge grava progresso a cada página, então uma interrupção no meio da varredura continua de
  onde parou, e a fase só vira `listada` quando o `cursor` esgotou.
- **Fase e trilha:** `criada → listada` e um evento em `ob_cx_events` com páginas, itens e novos.
- ⚠️ **Contrato CX-28:** `public_identifier` é gravado em **minúsculas** (CHECK nas três tabelas, a convenção do
  `ob_norm_linkedin`), e a retomada no meio da varredura (RF-03) é decisão desta tarefa: guardar o `cursor` ou relistar do
  zero (idempotente, ~4 s).
</requirements>

## Subtarefas

- [x] 2.1 RPC escritora idempotente (`ob_cx_network_apply`), com o contrato de retorno que a edge reporta.
- [x] 2.2 Edge `ob-cx-list`: paginação por `cursor`, falha fechada, classificação de erro e gravação por página.
- [x] 2.3 Suíte Node da edge (sem rede): paginação até `null`, `limit` que devolve menos que o pedido, falha fechada,
  mapeamento dos campos, lista vazia como falha, resposta 401/403 e conta desconectada.
- [x] 2.4 Suíte de banco do escritor: relistar não duplica, não reabre removido, contadores corretos.
- [x] 2.5 Integração real na conta de Karime Kumagai (`br`, ativa, sem campanha no ar): a rede inteira, auditada por
  `net._http_response` em **forma** (chave, tipo, tamanho), nunca conteúdo de perfil.
- [x] 2.6 Snapshot da edge em `edge-functions/ob-cx-list/index.ts`, `INDEX.md` e contratos.
- [x] 2.7 **Gesto manual da dona:** apagar a sonda `ob-probe-conexoes` **pelo painel** — o MCP não apaga edge.
  ✅ Conferido em 14/10: a sonda **não aparece mais** em `list_edge_functions` (o gesto foi feito pelo painel, fora
  desta sessão).

## Detalhes de implementação

Ver `techspec.md` § "Pontos de integração" (linha da Unipile) e § "Principais interfaces" (contrato da edge). A prova
de premissa, com os campos, tempos e a armadilha do `limit`, está em [`../../CLAUDE.md`](../../CLAUDE.md) § "(a) A
Unipile lista a rede inteira". Prior art de chamada ao mesmo endpoint em produção:
`../../fase2d/edge-functions/unipile-accept-reconcile/index.ts`.

## Critérios de sucesso

- A rede da conta de teste entra **inteira**, com `cursor_esgotado: true`, e o número de itens casa com o medido na
  prova (811 na conta da Karime, reconferido no dia).
- Rodar a listagem duas vezes seguidas deixa os contadores **iguais** na segunda (`novos: 0`) e não cria linha nova.
- **Zero visita de perfil e zero consumo de cota** gerados pela tarefa: nenhuma chamada a endpoint de perfil, nenhum
  `li_outbox`, nenhuma reserva em `li_senders`.
- Segredo errado devolve 401 **sem** chamada externa; conta desconectada devolve motivo próprio, não erro genérico.
- Interromper no meio da segunda página e chamar de novo termina a rodada sem item perdido nem duplicado.

## Testes da tarefa

- [x] **Testes unitários** — suíte Node da edge (2.3) e suíte de banco do escritor (2.4).
- [x] **Testes de integração** — a chamada real da 2.5, auditada por `net._http_response`; os três bloqueios
  (segredo ausente, segredo errado, rodada inexistente) **sem** chamada ao provedor.
  ⚠️ Ao vivo rodaram **sem header**, **segredo errado** e **rodada inexistente**; o **segredo ausente** (`LI_PUSH_SECRET`
  fora dos Edge Function Secrets) só foi provado em fixture (`008`, teste 03) — tirar o segredo do projeto derrubaria as
  outras edges que o usam.
- [ ] **Testes E2E** — não se aplica nesta tarefa.

## Arquivos relevantes

- `techspec.md` § "Pontos de integração" · § "Principais interfaces".
- `../../CLAUDE.md` § prova de premissa (a).
- `../../fase2d/edge-functions/unipile-accept-reconcile/index.ts` — prior art do mesmo endpoint.
- `../../edge-functions/ob-probe-conexoes/index.ts` — a sonda a apagar (2.7).
- **Criados (proposta):** `edge-functions/ob-cx-list/index.ts` · `../../007_ob_cx_network_apply.sql` + `.test.sql` ·
  `../../008_ob_cx_list.unit.test.mjs`.
