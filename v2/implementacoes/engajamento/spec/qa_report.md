# Relatório de QA - Rotina de Engajamento no LinkedIn (v1, curtir/reagir)

## Resumo
- Data: 2026-09-11, verificação entre 04:59 e 05:15 UTC (00:59–01:15 em Nova York, fora da janela comercial)
- Status: **APROVADO, com ressalvas**. Ver *Conclusão*.
- Total de Requisitos: 17 numerados. **16 no escopo**; o RF-11 está fora do escopo do v1 desde 2026-09-09.
- Requisitos Atendidos: **16/16**
- Bugs Encontrados: **5**, todos de severidade baixa, nenhum defeito de produto (`bugs.md`)

## Como este QA foi feito e por que diverge do `execute_qa.md`

O `execute_qa.md` pressupõe uma aplicação web em `localhost`, com Playwright, screenshots e verificação visual.
**Esta feature não tem tela.** Ela é feita de:
- funções plpgsql e um cron no Supabase;
- três edge functions;
- uma skill conversacional pt-BR no plugin `outbound-campaigns`.

A `techspec.md` (§ Testes E2E) e a `10_task.md` já registram que "Playwright não se aplica". O Playwright MCP também
não está disponível neste ambiente. Cada etapa do processo foi traduzida para a superfície real:

| Etapa do `execute_qa.md` | O que foi feito no lugar |
|---|---|
| Ambiente em localhost | Banco de produção `pbvjsixlqnuzcnqahbxu`, só leitura, e os arquivos de `outbound_machine` |
| E2E com Playwright | Chamadas às funções que a skill usa, **simuladas dentro de blocos que abortam** (nada foi gravado), mais leitura do estado vivo e das edges publicadas |
| Screenshots de evidência | A saída da consulta ou do teste, citada em cada linha e reproduzível |
| Acessibilidade (WCAG 2.2) | Critérios que valem para texto em terminal, aplicados aos blocos de mensagem da skill |
| Verificação visual | Legibilidade dos blocos em terminal: rótulos, estados por escrito, sem depender de cor |

**Restrições de segurança respeitadas:**
- **A piloto está `active`.** Nenhuma escrita foi feita. Toda simulação rodou em `do $$ … raise exception $$`, que desfaz a transação inteira, inclusive o `net.http_post` (#51).
- **As suítes SQL 009–015 não foram reexecutadas.** Elas recusam rodar com rotina `active` (#60), e as 001–008 também não, para não disputar tabela com a piloto. O placar delas é o da 10.0, de hoje cedo. **Nenhuma migration foi aplicada depois** (a última é `ob_eng_status_v2_conta_que_reagiu`, 2026-09-10 22:16 UTC), então o "arquivo = banco 18/18" daquela rodada continua valendo.
- **A simulação de ativação (`ob_eng_activate(…, true)`) foi bloqueada** pelo classificador de permissões desta sessão e **não foi contornada**. O RF-16 fica com a evidência das suítes 013 e 015 e com o registro real da ativação da piloto.

## Requisitos Verificados

| ID | Requisito | Status | Evidência |
|----|-----------|--------|-----------|
| RF-01 | Criar rotina (nome, alvo, contas, reação, duração) | PASSOU | Simulação de criação ao vivo: nome repetido → `nome_duplicado` com sugestão; reação inexistente → `reacao_invalida` com a lista das 6 aceitas; criação válida → "criada PAUSADA e não faz nada ainda". Contagem de rotinas antes = depois = 3. A assinatura de `ob_eng_create_routine` não tem parâmetro de status (catálogo) |
| RF-02 | Rotina independente, sem campanha | PASSOU | Rotina real `Engagement Networking - Rodrigo - Set/26` existe sem campanha de origem. Caminho CSV sem `confirm` (#96): suítes 013 (31/31) e 013 `.unit` (49/49 com LF). **Não reexecutado ao vivo**, porque exige upload no Storage (escrita) |
| RF-03 | Alvo por CSV e/ou campanha | PASSOU | Carga simulada por lista → `origem: lista`. `NULL` numa rotina sem campanha → recusa `sem_origem`. Carga por campanha real: suíte 015 (502 entram, 1 empresa bloqueada) |
| RF-04 | Reação padrão like, configurável entre as 6 | PASSOU | O banco aceita exatamente `like/celebrate/support/love/insightful/funny`. Criação com `linkedin_celebrate` aceita. A edge publicada `unipile-push` v30 valida o mesmo conjunto e traduz para o valor nu da API v1. Default `linkedin_like` nas 3 rotinas |
| RF-05 | Posts recentes e novos, com teto por lead | PASSOU (suíte) · produção pendente | `pickPosts` = todos os posts novos + N antigos, na edge publicada v5 (igual ao arquivo). O teto por lead é aplicado depois do dedup. Suíte da varredura **60/60** (rodada agora). **Nenhuma varredura real ainda**: a janela da piloto abre às 13:00 UTC |
| RF-06 | Multiconta, rodízio, 1 conta fixa por lead | PASSOU | As 5 pessoas da piloto estão na mesma conta fixa. A edge publicada recusa com 409 conta diferente da fixa. A carga simulada devolve `distribuicao[]` com carga local e global por conta (#43). Suíte 008 **72/72** (10.0) |
| RF-07 | Teto diário por conta, conservador, adia | PASSOU | `daily_react_cap` é coluna própria: 80 em 12 contas e **5** na do Rodrigo. O status da piloto mostra `left_today 5 / used_today 0`. Métrica 5.3 do GO-LIVE: **0 dias acima do teto** no registro inteiro. Reserva no disparo: suíte 010 **12/12**; adiar: 014 bloco 6 (10.0) |
| RF-08 | Só na janela comercial, no fuso da conta | PASSOU (ao vivo) | Tick simulado às 01:02 em Nova York → `fora_da_janela: true`, 0 varreduras e 0 reações disparadas. Janela `us` = 9h–18h seg–sex `America/New_York`. `janela_horaria_aberta: false` no status das duas contas |
| RF-09 | Não engaja empresa bloqueada, opt-out nem quem respondeu | PASSOU (ao vivo) | Carga simulada com 2 pessoas reais descadastradas → `opt_out: 2`, `criados: 0`. Com 2 pessoas que responderam → `ja_respondeu: 2`, `criados: 0`. Nenhuma das 5 pessoas da piloto está suprimida agora (`ob_eng_lead_suppression`). Empresa bloqueada: 015 (Sunwest Bank) e 008 |
| RF-10 | Parar só interrompe ações futuras, reações ficam | PASSOU (ao vivo, simulado) | Parada simulada na piloto:<br>• `pausar` → `reversivel: true`, `status_depois: paused`, `reacoes_no_ar`, `disparos_possivelmente_em_voo` e o texto "as reações já feitas continuam públicas";<br>• `encerrar` → `reversivel: false`.<br>A `unipile-push` publicada reconfere rotina e alvo `active` antes de chamar o LinkedIn. A skill tem o bloco `PARAR` obrigatório |
| RF-11 | ~~Desfazer~~ | N/A (fora do escopo) | Invariantes do v1 conferidos:<br>• **0** linhas `undone` ou com `undone_at`;<br>• a ação `unreact` da edge publicada devolve 501 `unreact_out_of_scope_v1` **sem chamar o provedor**;<br>• não existe `ob_eng_undo` no catálogo |
| RF-12 | Editar duração, reação, contas e leads daqui pra frente | PASSOU (ao vivo, simulado) | • duração 1 → 14 recalcula o fim para 24/09;<br>• desligar o filtro de IA na piloto → avisos `triagem_desligada_sem_barreira` e `rotina_no_ar_vale_no_proximo_ciclo`;<br>• teto diário maior que o total → `teto_invalido`;<br>• remover a única conta → `sem_conta_restante` com 5 órfãos previstos.<br>Suíte 011 **93/93** (10.0) |
| RF-13 | Encerra sozinha no fim da duração | PASSOU (suíte) | O fim é derivado da duração (trigger, confirmado na edição simulada). O tick encerra rotina vencida antes de reagir: 014 bloco 10 (**45/45**). O evento `completed` chega pelo mesmo `ob_eng_lifecycle_log` (#84) |
| RF-14 | Status em 4 blocos, com detalhe por lead = lista de remoção | PASSOU (ao vivo) | `ob_eng_status` da rotina `_eng3…` devolve progresso, volume, `detalhe_por_lead` e saúde. A publicação traz `post_url`, `reagiu_em` e **`conta_nome` = Karime Kumagai** (o perfil que curtiu); `sem_url_no_ledger: 0`, `detalhe_truncado: false`. Métrica 5.5: `sem_rastro = 0` |
| RF-15 | Sem ação não é erro | PASSOU (suíte) · produção pendente | A edge publicada devolve 200 com `noop` em `no_posts`, `profile_not_found`, `account_unavailable` e `post_not_found`; sentinelas no alvo, rotina segue. 014 (a pessoa sem posts vira no-op). **Nenhum caso real ainda**, porque a piloto não varreu |
| RF-16 | Resumo de confirmação e "sim" explícito antes de ativar | PASSOU (suíte + registro real) | Ativação simulada ao vivo **não executada** (bloqueio de permissão). Cobertura: 013 asserção 07 (ativar sem carga = `sem_alvo`, a ordem é a única aceita), 015 R08/R08b (resumo com alcance e aviso de mercado, dados reais). A skill tem o `RESUMO-ATIVACAO` com parágrafo de irreversibilidade obrigatório. A piloto foi ativada pela função: evento `eng_lifecycle:activated` às 04:35:20, entregue ao Discord às 04:35:20.97 |
| RF-17 | Tudo em pt-BR pelo plugin, sem SQL | PASSOU, com ressalva | Suíte de texto **49/49** com LF, com jargão proibido nas falas (#101). Ressalvas: **BUG-01** (47/49 em checkout Windows) e plugin **0.3.0** nesta máquina, onde `/engajamento` ainda não aparece (bloqueio B1, por máquina) |

## Testes E2E Executados

| Fluxo | Resultado | Observações |
|-------|-----------|-------------|
| Motor agendado: `ob_eng_tick` (jobid 59) e alertas (jobid 38) | PASSOU | 8 execuções seguidas `succeeded` no 59; **0 falhas em 24h** nos dois |
| Tick simulado fora da janela | PASSOU | `fora_da_janela: true`, nada disparado, `push_secret_present: true` |
| Criar: recusas e aviso de mercado cruzado | PASSOU | `nome_duplicado`, `reacao_invalida`; rotina `br` com conta `us` → `contas_de_outro_mercado`. Nenhuma rotina criada |
| Carregar: supressão com pessoas reais | PASSOU | opt-out 2/2 e já-respondeu 2/2 barrados; `sem_origem`; `sem_conta_disponivel` com o motivo "desconectada" |
| Ativar (simulado) | NÃO EXECUTADO | Bloqueado pelo classificador de permissões; coberto por 013 e 015 (placares da 10.0) |
| Parar: pausar e encerrar (simulado, piloto) | PASSOU | Dois gestos distintos, reações no ar informadas, nada aplicado |
| Editar: duração, filtro de IA, tetos, contas (simulado) | PASSOU | Avisos e recusas corretos, efeitos projetados |
| Status e lista de remoção manual (real) | PASSOU | Perfil que curtiu vem do registro, com link e data |
| Pedido de desfazer | PASSOU (texto + edge) | O bloco `PEDIDO-DESFAZER` da skill recusa sem prometer e entrega a lista. A edge recusa `unreact` sem tocar o provedor. Registro sem `undone` |
| Alertas: ciclo de vida e saúde | PASSOU | Ativação da piloto entregue (`posted_at` preenchido); 0 alertas `eng_*` abertos; suíte da edge de alertas **32/32** (rodada agora) |
| Edges publicadas = arquivos | PASSOU (conferência pontual) | `unipile-push` v30, `ob-eng-scan-posts` v5, `ob-engine-alert` v7: 5 trechos críticos de cada uma presentes nos arquivos, mesma estrutura de funções. Não é diff byte a byte |
| Métricas do PRD (GO-LIVE §5) | PASSOU no que já é mensurável | 5.3 = 0 dias acima do teto; 5.5 `sem_rastro = 0`; `undone = 0`. 5.1 (cobertura), 5.2 (falha), 5.4 (janela) e 5.6 (parada) dependem da piloto reagir |
| Suítes Node (rodadas agora) | 60/60 · 32/32 · 47/49 (49/49 com LF) | A diferença é o BUG-01 |
| Suítes SQL 001–015 | NÃO REEXECUTADAS | Guarda #60 com a piloto `active`; placares da 10.0 válidos, sem migration desde então |

## Segurança (verificação complementar)

| Item | Resultado |
|---|---|
| RLS nas 6 tabelas `ob_eng_*` | Ligada, com uma política `team_read` só de leitura para `authenticated` e `is_luby_team()`; nada para `anon` |
| Funções de escrita (`create`, `load_targets`, `activate`, `stop`, `edit_*`, `record_action`, `tick`, `reserve_react`, `lifecycle_*`) | `SECURITY DEFINER`, `search_path` fixado, **sem EXECUTE para `anon` nem `authenticated`** |
| Edges do motor | `verify_jwt=false` com gate `x-li-secret` nas ações de escrita (`react`, `unreact`, varredura, alertas) |
| Advisor | Um único apontamento do subsistema: `ob_eng_lifecycle_notifiable` com `search_path` mutável → **BUG-02** |

## Acessibilidade

Critérios WCAG 2.2 que valem para texto conversacional em terminal, aplicados aos blocos de `mensagens-engajamento.md`:

- [x] **Sem depender de cor (1.4.1):** estados escritos por extenso ("no ar", "parada", "encerrada"); emoji só como enfeite, regra explícita no topo do arquivo.
- [x] **Rótulos descritivos (2.4.6):** números sempre com unidade ("14 pessoas", "3 de 7 dias").
- [x] **Mensagens de erro claras e acionáveis (3.3.1 / 3.3.3):** toda recusa diz o que houve, o que não aconteceu e o próximo passo; as funções devolvem `motivo` e `sugestao` legíveis, conferido ao vivo.
- [x] **Confirmação antes de ação irreversível (3.3.4, análogo):** simular → mostrar → "sim" → aplicar; parar não pede confirmação, começar pede.
- [x] **Linguagem simples, sem jargão (3.1.5, análogo):** o jargão é proibido nas falas por teste (#101).
- [ ] **Estrutura e relações (1.3.1):** a tabela do `RESUMO-ATIVACAO` não tem cabeçalho → **BUG-04**.
- [ ] **Consistência (3.2.4):** o "limite do dia" do status não segue a regra "uma linha por perfil" que o resumo já usa → **BUG-05**.
- n/a Navegação por teclado, alt text, contraste e labels de formulário: não existe interface gráfica.

## Bugs Encontrados

| ID | Descrição | Severidade | Evidência |
|----|-----------|------------|-----------|
| BUG-01 | A suíte de texto da skill dá 47/49 em checkout Windows (CRLF); 49/49 com LF | Baixa | `git ls-files --eol` → `i/lf w/crlf`; execução com hook de LF |
| BUG-02 | `ob_eng_lifecycle_notifiable` com `search_path` mutável e EXECUTE para `anon`/`authenticated` | Baixa | `pg_proc.proconfig = null`, `has_function_privilege`, Security Advisor |
| BUG-03 | As receitas dizem "e ativar em seguida" e "e reativar" depois de estender o prazo, em conflito com a regra #103 | Baixa | `receitas-engajamento.md` linhas 185 e 219 × `SKILL.md` 157–160 |
| BUG-04 | Tabela do `RESUMO-ATIVACAO` sem cabeçalho | Baixa | `mensagens-engajamento.md` linhas 59–60 |
| BUG-05 | "Limite do dia" do status prevê um único perfil | Baixa | `mensagens-engajamento.md` linha 109 |

Detalhe, correção sugerida e reteste de cada um: `bugs.md`.

## Observações fora do escopo desta feature

Estes pontos são do motor pré-existente, não de `ob_eng_*`. Ficam registrados para quem cuida do motor.

1. **A ação `lookup` da `unipile-push` não passa pelo gate `x-li-secret`** (só `invite`, `message`, `withdraw`, `react` e `unreact` passam), e a edge roda com `verify_jwt=false`.
   - Quem souber a URL consegue ler perfis usando a cota de uma conta viva de outbound.
   - Com `outbox_id`, também atualiza a linha de `li_outbox`.
   - É anterior à 3.0 e não foi introduzido por esta feature, mas mora na mesma edge.
2. **`li_market_config` guarda a URL do webhook do Discord numa coluna de tabela.**
   - A tabela tem RLS sem política, então só o `service_role` lê.
   - É o desenho que a techspec cita ("por mercado via `li_market_config`"), mas destoa da regra "segredo no Vault ou em Edge Secret".
   - O valor não foi reproduzido neste relatório.

## Pendências operacionais (não são bugs)

- **O resultado da piloto é a verificação que falta das metas do PRD** (≥ 90% de cobertura, falha < 5%, 0 contas bloqueadas).
  - A primeira janela abre **hoje às 13:00 UTC** (9h em Nova York), e é a **única** janela útil: a rotina foi ativada numa sexta, com 3 dias.
  - Observar pelas consultas do `GO-LIVE.md` §3.3; critérios de escalar e de parar na §3.4.
  - Na primeira varredura, conferir `llm_calls > 0` e `llm_errors = 0` (item 3 do checklist, hoje só indireto).
- **Plugin 0.3.0 nesta máquina**, com uma cópia duplicada vinda de `local-desktop-app-uploads`: `/engajamento` não aparece aqui até atualizar.
- **Suítes SQL:** reexecutar 001–015 **a partir dos arquivos** assim que a piloto terminar ou for pausada, junto com a correção do BUG-02.

## Conclusão

**APROVADO, com ressalvas.** Os 16 requisitos do escopo estão implementados e verificados.

- **Verificados ao vivo** contra o banco de produção, sem gravar nada: RF-01, 03, 04, 06, 07, 08, 09, 10, 12 e 14, além dos invariantes do RF-11.
- **Verificados por suítes** executadas a partir dos arquivos hoje e ainda válidas (nenhuma migration desde então): RF-02, 05, 13, 15 e 16.

Nenhum dos cinco bugs gera ato público indevido, fura supressão, teto ou janela, ou compromete a lista de remoção
manual, que é a contrapartida do RF-11 ter saído do escopo. Os três de texto (BUG-03 a BUG-05) valem a correção
antes do próximo publish do plugin. O BUG-01 é do próprio processo de QA: sem ele, a próxima pessoa no Windows vê
vermelho numa suíte verde.

As ressalvas que impedem um "aprovado" sem qualificação:
1. As **metas mensuráveis do PRD** só existem depois que a piloto reagir. Isso acontece a partir de hoje, 13:00 UTC.
2. A **simulação de ativação** não pôde ser reexecutada nesta sessão.
3. **Varredura, reação e "sem ação"** ainda não aconteceram em produção: a piloto não varreu.

Se a piloto violar qualquer critério de "parar na hora" do `GO-LIVE.md` §3.4, este parecer cai para **REPROVADO** e
tem de ser refeito.
