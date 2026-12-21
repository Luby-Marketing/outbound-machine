# 🔑 Credenciais necessárias — a Máquina

> **Este documento lista NOMES e ONDE cada credencial mora. Nunca valores.**
> Se você veio aqui procurando um valor para copiar: ele não está aqui e não deve estar. Pegue no
> Supabase (Vault ou Edge Function Secrets), que é onde ele vive.

Levantado do código (`Deno.env.get(...)` em todas as edge functions) e do `vault.secrets` do projeto
em **25/08/2026**. Se uma edge function nova pedir env var nova, atualize esta lista.

---

## 0. O projeto

| | |
|---|---|
| **Supabase** | `nearsmart` — ref `pbvjsixlqnuzcnqahbxu` (us-east-2) |

Tudo — schema, RPCs, `pg_cron`, edge functions — vive aí. **Não existe outro ambiente.**

---

## 1. Onde uma credencial pode morar (são 3 lugares diferentes)

| Lugar | Quem lê | Como se cria |
|---|---|---|
| **Supabase Vault** (`vault.secrets`) | o **SQL** — RPCs e crons, via `net.http_post` | `vault.create_secret(...)` |
| **Edge Function Secrets** | o **Deno** — `Deno.env.get("NOME")` | Dashboard → Edge Functions → Secrets |
| **Colunas de config no banco** | o motor, em runtime | `UPDATE` na tabela |

⚠️ **A armadilha nº 1:** `OB_PUSH_SECRET` e `LI_PUSH_SECRET` existem nos **dois primeiros** lugares
e precisam ter **o mesmo valor**. O SQL manda o header, o Deno confere. Trocar em um só = tudo
passa a devolver 401.

⚠️ **A armadilha nº 2:** criar um secret no Vault **não faz nada sozinho**. A linha que o
referencia (ex.: `ob_reply_mailboxes.imap_secret_name`) tem que ser reapontada para o nome novo.

---

## 2. Supabase Vault

| Nome | Para que serve |
|---|---|
| `OB_PUSH_SECRET` | Gate do canal **e-mail** + da **ingestão**. Vai no header `x-ob-secret`. |
| `LI_PUSH_SECRET` | Gate do canal **LinkedIn**, do **warm-up** e dos **alertas**. Header `x-li-secret`. Também o que o kick da leitura do site (`ob_cx_site_kick`, chamado pelo cron `ob_cx_site_poll` e pela skill `campanha-conexoes`) lê para chamar a edge `ob-cx-site` — o mesmo valor do Edge Function Secret de mesmo nome. |
| `imappw-<email>` | Senha de app **IMAP** de cada caixa de resposta. Uma por caixa (**34** hoje). Apontadas por `ob_reply_mailboxes.imap_secret_name`. |
| `OB_COLD_CALL_WEBHOOK_TOKEN` 🆕 | Segredo que vai **no caminho** do webhook de telefone do Apollo (`ob-cold-call-phone-webhook/<token>`; o Apollo não manda header). Criado em **14/10/2026**, gerado no próprio banco; lido pelas duas edges do cold call pela RPC `ob_cold_call_webhook_token()`. ⚠️ Aparece na URL dos logs de acesso das edges: ao consultar logs, nunca imprimir a URL inteira. Trocar = `vault.update_secret`; não há outro lugar para atualizar. |
| `CRON_SECRET_OUTBOUND_JOURNEY` | ⚠️ **Legado** — da jornada antiga (`sync-outbound-journey`), não do motor `ob_*`. |

Conferir os nomes (**sem** expor valor):

```sql
select name, created_at::date from vault.secrets order by name;
```

---

## 3. Edge Function Secrets

### Injetados automaticamente pelo Supabase — você não configura

| Nome | Usado por |
|---|---|
| `SUPABASE_URL` | todas as 20+ edge functions |
| `SUPABASE_SERVICE_ROLE_KEY` | todas — é o que dá `BYPASSRLS` |

### Você configura à mão

| Nome | Serviço | Quem usa |
|---|---|---|
| `OB_PUSH_SECRET` | interno | `email-push` · `email-push-batch` · `email-reply-check` · `ob-ingest-leads` · `ob-enrich-leads` · `gen-email-copy` · `ob-cold-call-enrich` |
| `LI_PUSH_SECRET` | interno | `unipile-push` · `unipile-accounts` · `unipile-admin` · `unipile-accept-reconcile` · `ob-profile-insights` · `warmup-send` · `warmup-alert` · `ob-engine-alert` · `ob-eng-scan-posts` · `ob-li-engage` · `ob-cx-list` · `ob-cx-enrich` · `ob-cx-ai` · `ob-cx-sheet` (as quatro das conexões; a skill `campanha-conexoes` as chama com o valor do Vault) · `ob-cx-site` (a leitura do site da empresa; quem a chama é o `ob_cx_site_kick`, com o valor do Vault) |
| `RESEND_API_KEY` | **Resend** | `email-push` · `email-push-batch` · `email-inbound` · `warmup-send` |
| `RESEND_WEBHOOK_SECRET` | **Resend** | `resend-webhook` · `email-inbound` — valida a assinatura do webhook de eventos |
| `RESEND_INBOUND_SECRET` | **Resend** | `email-inbound` — valida o webhook de **recebimento** |
| `UNIPILE_API_KEY` | **Unipile** | as 4 `unipile-*` · `ob-profile-insights` · `ob-eng-scan-posts` · `ob-li-engage` · `ob-cx-list` (a rede de 1º grau) · `ob-cx-ai` (os posts da própria conta, para o cartão de voz) |
| `UNIPILE_DSN` | **Unipile** | idem — é o host da sua instância, vem junto com a chave |
| `OPENROUTER_API_KEY` | **OpenRouter** | `gen-li-copy` · `gen-email-copy` · `gen-li-copy-preview` (bancada de prompt, sem registro) · `ob-profile-insights` · `unipile-admin` · `ob-eng-scan-posts` (triagem de curtida) · `ob-li-engage` (as duas triagens, o redator e o juiz do comentário; sempre com `data_collection:"deny"`) · `ob-cx-ai` (a nota das conexões e o juiz que a confere — tarefa 5.0 —, o cartão de voz, o copy e o juiz do copy — tarefa 6.0 de `conexoes/`, 15/10; `data_collection:"deny"` fixo) · `ob-cx-site` (a decisão sobre a página inicial do site da empresa, pelo roteador `typesafe/jev-router` **sem** `data_collection:"deny"` — decisão da dona: site público de empresa —, e o resumo do aprofundamento, no Sonnet 5.5 **com** `deny`). Também o leitor local da skill de conexões (`plugins/.../campanha-conexoes/leitor/`, no computador de quem roda a análise) e a sonda `ob-ia-saldo`. Registram cada chamada em `ob_ia_chamadas` (avisos `openrouter_*`): `gen-li-copy`, `gen-email-copy`, `ob-profile-insights`, `ob-eng-scan-posts`, `ob-li-engage`, `ob-cx-ai`; não registram: `gen-li-copy-preview`, `unipile-admin` e o leitor local (tarefa 13.0, 21/12). É o que paga a IA. **Sem ela (ou sem crédito), desde 21/12/2026:** as mensagens e e-mails de IA esperam (a `gen-li-copy`/`gen-email-copy` gravam a causa, não gastam tentativa e retomam sozinhas quando a conta volta; antes da tarefa 13.0 a pessoa ia a erro — 21/10 e 23/11); a análise de perfil sai sem o resumo; a triagem de curtidas e o preparo de comentário param (nada é publicado); a rodada de conexões para e **não volta sozinha**. O motor avisa no Discord (`openrouter_config:sem_credito` 🔴, `openrouter_saldo`); a sonda lê o saldo de hora em hora com esta mesma chave (`/credits` responde 200 — conta de organização, sem chave de gestão). `ob-cx-site` está desligada (410) desde a tarefa 9.8 de conexões |
| `APOLLO_API_KEY` | **Apollo.io** | `ob-enrich-leads` · `ob-cold-call-enrich` (14/10/2026: busca de telefone com `reveal_phone_number`; o celular revelado sai do mesmo saldo de créditos) |
| `APIFY_API_TOKEN` 🆕 | **Apify** (atores `harvestapi~*`) | criado em **13/10/2026** para a prova de premissa de `prd-campanha-conexoes` — enriquecer perfil e empresa do LinkedIn **sem a sessão de nenhuma conta**. **Dona desde 14/10: a edge `ob-cx-enrich`** (tarefa 3.0), que o manda no header `Authorization: Bearer` (nunca na URL). A sonda temporária `ob-cx-probe-apify` (3.1) foi desativada em 15/10 e **apagada pela dona em 21/10**. **Não está no Vault e não precisa**: quem chama é o Deno, não o SQL. 💸 **Gasta dinheiro**: cada run sai com teto duro no próprio run (`maxTotalChargeUsd`) e dentro do teto da rodada (`ob_cx_rounds.budget_usd`). Trocar o token: Edge Function Secrets, vale sem redeploy. |
| `CRAWL4AI_API_KEY` 🆕 | **crawl4ai Cloud** (leitura de sites, API hospedada) | **`ob-cx-site`** — a leitura do site da empresa de cada conexão (`prd-site-empresa-e-ofertas`; criada para a sonda de 20/10, dona desde a 3.0, 21/10). Vai no header da API do provedor, nunca na URL. **Não está no Vault e não precisa**: quem chama o provedor é o Deno. 💸 ⚠️ **Esta chave contrata plano e compra crédito no cartão da conta** — não é só de leitura. Hoje a conta está no **plano gratuito** (1.000 créditos por mês, 10 leituras por minuto, 2 ao mesmo tempo; sem cartão) por decisão da dona até a skill ser validada; **antes de qualquer plano pago, configure o teto de gasto mensal da conta** (`spend_cap`, hoje 0 — o PRD pede US$ 20 no início, RF-23). Crédito ou teto do mês esgotado = `402 no_credit`/`plan_cap`/`spend_cap`: a leitura do site **para inteira** (`site_credito_esgotado`) até alguém repor e a skill religar com o "sim" do dono (`ob_cx_site_retomar`). O provedor guarda as páginas num cache compartilhado e os registros de uso por até 13 meses (empresa em Singapura) — aceito para site público de empresa. Ritmo e simultaneidade são configuração, não credencial: `CRAWL4AI_POR_MINUTO` e `CRAWL4AI_SIMULTANEAS` (opcionais; sem eles, o ritmo do plano gratuito). Trocar a chave: Edge Function Secrets, vale sem redeploy. |
| `DISCORD_WEBHOOK_URL` | **Discord** | `ob-engine-alert` · `warmup-alert` — canal de alertas |
| `DISCORD_WEBHOOK_URL_US` | **Discord** | `email-inbound` · `unipile-admin` — canal do mercado US |
| `OB_ENGINE_ALERT_DISCORD_WEBHOOK` | **Discord** | `ob-engine-alert` — canal só dos alertas de saúde do motor |
| `WARMUP_ALERT_DISCORD_WEBHOOK` | **Discord** | `warmup-alert` — canal só dos alertas de warm-up |
| `IMAP_REPLY_HOST` / `IMAP_REPLY_PORT` / `IMAP_REPLY_USER` | provedor de e-mail | `email-reply-check` (o poller IMAP — **cron desligado** desde 28/07/2026) |
| `OB_INBOUND_FALLBACK_TO` | — | `email-inbound`. **Não é credencial**, é o e-mail que recebe resposta órfã. |

---

## 4. Credenciais que moram em colunas do banco

Não são env vars — são valores sensíveis guardados em tabela de config.

| Tabela.coluna | O que é |
|---|---|
| `li_market_config.discord_webhook_url` | Webhook do Discord **por mercado** (br/us). É segredo: quem tem a URL posta no canal. |
| `ob_reply_mailboxes.imap_secret_name` | **Ponteiro**, não segredo — o nome do secret no Vault. |
| `li_senders.unipile_account_id` | Identificador da conta LinkedIn dentro da Unipile. |
| `ob_campaign_senders.linkedin_account_id` | Idem, na amarração campanha × sender. |

---

## 5. Contas externas que precisam existir

| Serviço | Para que | Sem ela |
|---|---|---|
| **Supabase** | o motor inteiro | nada funciona |
| **Resend** | envio + eventos + recebimento de e-mail | canal de e-mail morto |
| **Unipile** | convites e mensagens no LinkedIn | canal de LinkedIn morto |
| **OpenRouter** | a copy gerada por IA (`gpt-4o-mini`), triagens e juízes do engajamento e das conexões | toques em modo `ai` esperam (não vão a erro desde 21/12) e o aviso `openrouter_*` abre; modo `template` sobrevive |
| **Apollo.io** | enriquecimento de audiência | só o `ob-enrich-leads` para |
| **Apify** | ler perfil e empresa do LinkedIn sem a sessão de ninguém (`/gerar-campanha-conexoes`) | a análise da rede não lê os perfis |
| **crawl4ai Cloud** | ler o site da empresa de cada conexão (`/gerar-campanha-conexoes`) — conta da Luby com **teto de gasto mensal** antes de qualquer plano pago | a leitura do site para; a análise segue só com o LinkedIn depois que o dono desiste dos sites que faltam |
| **Discord** | alertas de saúde e avisos de resposta | o motor roda cego |
| **Provedor de e-mail** (contas `@lubysoftware.*` / `@nearsmarter.com`) | as caixas remetentes e de resposta | sem remetente, sem envio |

---

## 6. Para trabalhar neste repositório

| | |
|---|---|
| **MCP do Supabase** | apontado em `pbvjsixlqnuzcnqahbxu`. É por onde se lê e se aplica migration. |
| **`gh` CLI** | autenticado na org `Luby-Marketing`, escopo `repo`. |

Nenhuma das duas é usada pelo motor em runtime — são acesso humano/ferramenta.

---

## 7. Regras

1. **Valor de credencial não entra em arquivo.** Nem em `.sql`, nem em `.ts`, nem em doc, nem em
   `settings.local.json`. O `.gitignore` bloqueia `.env`, `*.key` e `*.pem`, mas ele não te salva
   de colar uma chave no meio de um markdown.
2. **Edge function não usa `verify_jwt`.** Todas rodam `verify_jwt=false` e **falham fechado** no
   header (`x-ob-secret` / `x-li-secret`). O header É a autenticação — vazou, entrou.
3. **Rotacionou?** Troque nos **dois** lugares quando o nome existir nos dois (§1), e confira as
   linhas que apontam para o nome antigo.
4. **Sintoma ≠ causa.** `401` em massa = header dessincronizado. Falha de IMAP em ~1s = credencial
   recusada. 20s de silêncio = conta/serviço desativado, **não** rotacione a senha.
