# (Opcional) Enriquecer os leads em `people`/`targets` via Apollo

Pergunte na **Fase 5b**, depois de validar o CSV: *"Quer que eu busque automaticamente cargo, empresa e setor
dessas pessoas (via Apollo) para deixar as mensagens mais personalizadas? Ou seguimos só com o que veio na
planilha?"*

> ✅ **AUTOMATIZADO desde 23/07/2026.** O enriquecimento é uma edge function — **`ob-enrich-leads`** — que faz
> tudo em lote (people/bulk_match + organizations/bulk_enrich), com **dry-run**, **teto de créditos** e
> **reuso do que já existe na base**. Não é mais preciso chamar o MCP do Apollo lead a lead.
> O MCP continua útil para **conferir 1 pessoa** ou explorar o payload — uso interativo, nunca em lote.

## Por que enriquecer (o trade-off)

- **Sem enriquecer** (caminho padrão): a copy usa só o que veio no CSV (`first_name`, `company`, `title` +
  `variables`). Funciona 100% — os dois canais leem `ob_leads` direto.
- **Enriquecendo:** cria `people` + `targets` e liga `ob_leads.people_id`. A copy passa a ter **contexto de
  empresa** (indústria, descrição, headcount, país/cidade) e do perfil (cargo, senioridade), porque os geradores
  (`gen-li-copy`/`gen-email-copy`), quando há `people_id`, leem `people`+`targets` no lugar do `ob_leads` cru.
- **Custo:** créditos do Apollo, e nem todo lead casa. **Não é obrigatório para lançar** — dá para enriquecer
  depois; isso não muda quem está inscrito, só a riqueza da copy dos toques **ainda não enviados**.

---

## Como executar (2 passos: simular → confirmar → rodar)

**Sempre nesta ordem. Nunca rode o real sem mostrar o custo e ouvir "sim".**

### 1) Simular (não gasta nada)

```jsonc
// POST https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-enrich-leads
// headers: x-ob-secret: <OB_PUSH_SECRET do Vault>
{ "batch_label": "<rotulo-do-lote>", "dry_run": true }
```

Via SQL (que é como você chama, pelo `execute_sql`):
```sql
SELECT net.http_post(
  url := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-enrich-leads',
  headers := jsonb_build_object('Content-Type','application/json','x-ob-secret',
             (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name='OB_PUSH_SECRET')),
  body := '{"batch_label":"<rotulo>","dry_run":true}'::jsonb,
  timeout_milliseconds := 140000);
-- depois leia o resultado:
SELECT content FROM net._http_response ORDER BY created DESC LIMIT 1;
```

A resposta traz `reusados_sem_custo`, `a_enriquecer`, `ignorados` (+ `motivos_ignorados`) e
`creditos.estimativa_maxima`.

### 2) Traduzir para o usuário e PEDIR CONFIRMAÇÃO

Não mostre o JSON. Diga algo como:

> "Dos 120 contatos: **45 já tenho enriquecidos na base** (custo zero), **60 eu buscaria no Apollo** e **15 ficam
> de fora** (sem e-mail nem LinkedIn). O custo máximo seria de **60 créditos** — só paga pelos que forem
> encontrados. Posso rodar?"

### 3) Rodar de verdade

```jsonc
{ "batch_label": "<rotulo>", "dry_run": false, "max_credits": 200 }
```

Se a resposta vier com **`reinvocar: true`** (`parou_por` = `"tempo"` ou `"teto_de_creditos"`), **chame de novo
com o mesmo corpo** — o que já foi enriquecido não repete nem re-gasta. Avise o usuário: *"são muitos contatos,
vou fazer em partes"*.

### Parâmetros

| Campo | Default | Para quê |
|---|---|---|
| `batch_label` | — | o `variables._src` do lote (ou use `lead_ids: [...]`) |
| `dry_run` | **`true`** | segurança: só gasta com `false` explícito |
| `max_credits` | `200` | teto duro; ao bater, para e devolve `restantes` |
| `only_missing` | `true` | pula quem já tem `people_id` |
| `limit` | `500` | tamanho máximo do lote por chamada |

---

## O que a função faz por baixo (para você saber explicar)

1. **Classifica** os leads sem gastar nada: quem já existe enriquecido na base vira **reuso (0 crédito)** — a
   base tem ~19 mil `people` enriquecidos, então essa etapa costuma absorver boa parte do lote.
2. **Chama o Apollo** só para o resto, em blocos de 10, **em série** (para o teto de crédito ser exato).
   **Pessoa primeiro** — o match já traz a empresa embutida; o enrich de **empresa** (1 crédito por empresa
   casada) só roda para organização que veio **sem indústria/descrição**.
3. **Grava** via RPC: cria/atualiza `targets` → `people` → liga `ob_leads.people_id`.

**Regras que a função garante sozinha (não precisa lembrar delas):**
- **Nunca sobrescreve dado bom.** Em registro que já existe, só preenche campo **vazio** — `people`/`targets`
  são compartilhados com todo o outbound.
- **Nunca duplica** pessoa nem empresa (casa por e-mail / LinkedIn / domínio, tudo normalizado).
- **Não re-tenta quem o Apollo já não achou** (marca `enrich_status='no_match'`).
- **Herda o "não contatar":** se a pessoa está marcada como DNC, o lead também fica — a campanha não a contata.
- 🚫 Não usa `reveal_personal_emails`, `reveal_phone_number` nem waterfall (custo variável e assíncrono).

---

## Cuidados

- **Match parcial é normal.** Lead sem match segue sem `people_id` e a campanha roda igual, com os dados do CSV.
- ⚠️ **Não confunda com o pipeline `offer_status` da Talent Pool.** Aqui é só contexto de copy; a função
  **não toca** em `offer_status`.
- **Enriquecer depois também vale.** Rode a qualquer momento apontando para o mesmo `batch_label`.
