# Ingestão de leads em massa — endpoint `ob-ingest-leads` (server-side)

> **REGRA DURA — leia antes de tudo.** Para adicionar leads de um ARQUIVO **CSV** a uma
> campanha, você **NUNCA**:
> - lê o conteúdo do arquivo para o seu contexto (nada de `Read` no CSV de leads),
> - gera `INSERT INTO ob_leads ... VALUES (...)` inline,
> - raciocina linha a linha sobre quem já existe / o que duplica.
>
> Isso estourava o **"tamanho máximo da mensagem"** e não escala. Todo o trabalho pesado
> (parse, validação, dedup contra a base, inserção, matrícula) roda no **servidor**, na Edge
> Function `ob-ingest-leads`. Você só **orquestra as chamadas HTTP e relata os contadores**.
> Funciona em qualquer máquina do time **sem instalar nada** (usa `curl`, já presente no Windows).

## O que é
Edge Function `ob-ingest-leads` (Supabase nearsmart `pbvjsixlqnuzcnqahbxu`), que recebe o arquivo
via Storage e faz parse (**só CSV** — XLSX é rejeitado no upload), valida, **deduplica no servidor**
(por email OU linkedin, contra o `ob_leads` inteiro) e matricula na campanha via `ob_load_campaign`.

- **URL:** `https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-ingest-leads`
- **Auth:** header `x-ob-secret: <OB_PUSH_SECRET>` — pegue o valor no Vault (via MCP):
  `select decrypted_secret from vault.decrypted_secrets where name='OB_PUSH_SECRET' limit 1;`
- **Corpo:** JSON com `action`.
- **Formato:** **só CSV** (`.csv`). XLSX/Excel é **rejeitado no upload** (o parser de planilha estoura a
  memória do isolate em arquivos grandes) — exportar como CSV antes.
- **Limite:** 60.000 linhas por arquivo (acima disso: dividir em CSVs menores).

## Ações
| action | body | faz |
|---|---|---|
| `create-upload` | `{campaign_id, channels, batch_label, filename}` | cria o job + devolve `job_id` e `upload_url` (Storage) |
| `process` | `{job_id, dry_run:true}` | baixa, faz parse, valida + dedup-no-arquivo, insere no `ob_leads` só o que não existe, **simula** o enroll. status → `preview_ready` |
| `confirm` | `{job_id}` | matrícula REAL (`ob_load_campaign` dry_run=false). status → `done`. **É AQUI QUE PODE COMEÇAR A ENVIAR.** Remove o arquivo cru (PII) |
| `cleanup` | `{job_id}` ou `{storage_path}` | remove o arquivo cru do Storage (o `confirm` já faz isso sozinho) |
| `status` | `{job_id}` | devolve a linha do job (contadores) |

`channels` = `email` | `linkedin` | `both` — descubra pelos toques da campanha (passo padrão da skill),
não pergunte. `batch_label` = um rótulo do lote (ex.: `acme-2026-08`), usado como `variables._src`.

## Fluxo (é isto que a skill executa)
1. **Pegue o segredo** no Vault (MCP `execute_sql`, query acima). Guarde numa variável de shell.
2. **create-upload** → capture `job_id` e `upload_url`.
3. **Suba o CSV** com `curl` PUT direto na `upload_url` (o arquivo vai do disco pro Storage,
   **sem passar por você**):
   ```bash
   curl -s -X PUT "$UPLOAD_URL" --data-binary @"/caminho/leads.csv"
   ```
4. **process (dry_run=true)** → leia o job e **relate em português** (bloco de relato da skill):
   `rows_total`, `rows_valid`, `rows_rejected` (+ `rejected_sample`: linha e motivo),
   `inserted_new` (leads novos), `matched_existing` (já estavam na base),
   `enroll_preview_new` (quantos matriculariam), `enroll_preview_skip` (já matriculados / do_not_contact).
5. **Confirme com o usuário.** Se a campanha está **no ar**, avise que ao confirmar as pessoas
   começam a receber em minutos (regra de estado da skill). Só siga com o "sim".
6. **confirm** → status `done`; relate `enrolled`.

> ⚡ **Não precisa dividir em lotes nem converter nada.** O endpoint aguenta o CSV inteiro (milhares de
> linhas) numa chamada — teste real: 4.000 linhas em ~10s. Só divida se passar de 60.000 linhas.

### Exemplo de orquestração (um bloco de shell, sem dados passando por você)
```bash
SECRET='<pegue no Vault via MCP>'
FN='https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-ingest-leads'
FILE='/caminho/leads.csv'

# 1) create-upload
RESP=$(curl -s -X POST "$FN" -H "x-ob-secret: $SECRET" -H "Content-Type: application/json" \
  -d '{"action":"create-upload","campaign_id":"<UUID>","channels":"email","batch_label":"<lote>","filename":"leads.csv"}')
JOB=$(echo "$RESP"    | python -c "import sys,json;print(json.load(sys.stdin)['job_id'])")
URL=$(echo "$RESP"    | python -c "import sys,json;print(json.load(sys.stdin)['upload_url'])")
# 2) upload
curl -s -X PUT "$URL" --data-binary @"$FILE" >/dev/null
# 3) process (preview) — leia os contadores no JSON e RELATE ao usuário
curl -s -X POST "$FN" -H "x-ob-secret: $SECRET" -H "Content-Type: application/json" \
  -d "{\"action\":\"process\",\"job_id\":\"$JOB\",\"dry_run\":true}"
# 4) depois do "sim" do usuário:
curl -s -X POST "$FN" -H "x-ob-secret: $SECRET" -H "Content-Type: application/json" \
  -d "{\"action\":\"confirm\",\"job_id\":\"$JOB\"}"
```

## ⛔ Se a rede/sandbox BLOQUEAR o endpoint — NUNCA caia no inline
Se a chamada HTTP ao host da função falhar por restrição de rede ("domínio não liberado nesta sandbox/ambiente"):
**PARE. NÃO** leia o arquivo para o contexto, **NÃO** gere `INSERT` inline, **NÃO** use "rota alternativa /
script local" — esse é exatamente o caminho que causa o erro **"tamanho máximo da mensagem"** (foi o que
aconteceu num teste). Em vez disso, resolva a liberação do domínio `*.supabase.co` no ambiente CERTO:
- **claude.ai / Cowork (ambiente normal — é onde o time roda):** o usuário libera em **Configurações →
  Capacidades**: ligar o **acesso à rede** e adicionar `*.supabase.co` em **"Domínios adicionais permitidos"**.
  É **por usuário** (cada pessoa do time faz uma vez na própria conta). O **conector/MCP do Supabase já
  funciona sem isso** (tráfego de conector não passa pela rede do sandbox); só o upload/HTTP direto precisa da
  liberação.
- **Claude Code CLI / desktop (sandbox local, macOS/Linux/WSL2):** o domínio já está em `.claude/settings.json`
  (`sandbox.network.allowedDomains: ["*.supabase.co"]`). Se aparecer o prompt de aprovação, aprove e siga.
- **Claude Code na WEB (cloud environments — NÃO é o mesmo que claude.ai normal):** admin em
  `claude.ai/admin-settings` → **Cloud environments** → **Network access = Custom** → add `*.supabase.co`.
- **Regra:** em qualquer bloqueio, **pare e explique** como liberar o domínio. NUNCA troque isso por inline de
  linhas / geração de `INSERT` — o ponto inteiro do endpoint é que os dados não passam por você. E as chamadas
  HTTP podem ser feitas pelo que o ambiente oferecer (curl, ou `requests`/`fetch` no code tool) — o mecanismo é
  o mesmo: HTTP ao endpoint + PUT do arquivo na signed URL.

## Se o usuário mandar um link (Google Sheets) ou Excel (.xlsx)
Peça para **exportar/baixar como CSV** (Sheets: Arquivo → Baixar → CSV; Excel: Salvar como → CSV) e te
mandar o CSV — o endpoint ingere **só CSV**, não link nem XLSX.

## Enriquecimento
Continua separado (fluxo `enriquecimento-people.md`), apontando para o `batch_label` do lote novo.
Faça DEPOIS do `process` (os leads novos já existem no `ob_leads` com o `_src` = batch_label).

## Contadores no banco (auditoria)
`public.ob_import_jobs` (um por importação: status + contadores + `rejected_sample` + `enroll_result`)
e `public.ob_import_staging` (linhas parseadas por job). Consulte via MCP se precisar do status
de um job em andamento — nunca puxe o arquivo.
