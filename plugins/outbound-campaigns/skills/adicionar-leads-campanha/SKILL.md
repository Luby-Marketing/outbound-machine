---
name: adicionar-leads-campanha
description: >-
  Adiciona NOVAS pessoas (de uma planilha CSV) a uma campanha da Outbound Machine (motor ob_*, Supabase
  nearsmart pbvjsixlqnuzcnqahbxu) que JÁ EXISTE. USE quando o usuário quiser alimentar / abastecer / subir mais
  leads / incluir contatos numa campanha existente — "adicionar leads na campanha X", "subir mais essa lista na
  campanha", "abastecer a campanha", "incluir esses contatos na campanha que já criei". Para criar do zero use
  criar-campanha-outbound; para status use status-campanha-outbound. Só motor ob_* do nearsmart — NÃO Talent Pool
  ao vivo nem lemlist/Resend.
---

# Adicionar pessoas a uma campanha existente (`ob_*`)

## Antes de começar (obrigatório)
1. **Carregue a skill-base `motor-outbound-base`** (Skill tool) — contrato, receitas, contrato de CSV, e a regra
   de linguagem.
2. **O usuário é NÃO-técnico, mas entende de campanha.** Siga `como-falar-com-usuario.md`: linguagem de
   marketing, esconda a **máquina** (SQL/jargão), mas **mostre os detalhes de negócio e pergunte** (não confirme
   nada às cegas). Você faz o SQL por baixo.

## ⚠️ A diferença crítica vs. criar do zero
Ao criar, a campanha nasce pausada (revisa antes de enviar). Ao **adicionar numa campanha que já existe**, o
estado dela manda — e você precisa avisar em português:
- **Campanha já no ar (enviando)** → as pessoas novas **começam a receber em alguns minutos**, sem revisão.
  **Avise e peça confirmação explícita antes de carregar.**
- **Campanha pausada** → seguro; as pessoas entram paradas e só disparam quando alguém colocar no ar.

---

## Fluxo

### 1. Escolher a campanha (por nome)
⛔ **Use a receita e o bloco de `sql-receitas.md §0b` (picker)** — não monte a consulta nem a tabela do seu
jeito. ⚠️ **Não liste a partir de `ob_campaign_overview`**: aquela view só enxerga campanhas registradas, e
campanha criada fora do plugin (incluindo a **Talent Pool, que está no ar**) fica invisível.
Nunca peça "id"; o usuário escolhe pelo nome.

### 2. Descobrir os canais da campanha (bastidor)
Não pergunte quais canais — **descubra** pelos toques da campanha (consulte a base): tem toque de e-mail e de
LinkedIn → precisa dos dois no CSV; só um → só aquele. Isso define o que a planilha precisa ter.

### 3. Aviso de estado (em português)
Se a campanha está **no ar**, diga com clareza: *"Essa campanha já está enviando — as pessoas novas vão começar
a receber em alguns minutos, sem etapa de revisão. Confirma?"* Só prossiga com o "sim". Se pausada, avise que
entram paradas (seguro).

### 4. A planilha (CSV)
**Primeiro MOSTRE o formato.** ⛔ **Reproduza o BLOCO CANÔNICO de `csv-leads.md` ("Modelo para MOSTRAR")** —
o mesmo que a skill de criar usa —, escolhendo o exemplo dos canais DESTA campanha (descobertos no passo 2) e
mantendo os 5 bullets, inclusive o de **coluna extra vira variável da copy** (`{gancho}`). Ofereça o
arquivo-modelo `assets/modelo-leads.csv`. ⚠️ **SÓ CSV.** Se o usuário tiver Excel/planilha (.xlsx) ou um LINK
(Google Sheets), peça para **exportar/salvar como CSV** (Excel/Sheets: Salvar como / Baixar como → CSV) e te
mandar o CSV — é 1 clique. XLSX não é aceito (o parser server-side estoura a memória em arquivos grandes).

Só então peça o arquivo. ⛔ **A ingestão é 100% server-side pelo endpoint `ob-ingest-leads` — SIGA
`ingestao-leads-endpoint.md`.** NUNCA leia o arquivo para o seu contexto, NUNCA gere `INSERT` inline, NUNCA
raciocine linha a linha sobre duplicados — isso estoura o **"tamanho máximo da mensagem"** e não escala. Você
só chama `create-upload` → sobe o arquivo com `curl` → `process` (dry-run) e **relata em português** o preview:
quantas válidas, quantas rejeitadas (linha + motivo, do `rejected_sample`), quantas são **leads novos** vs
**já existiam na base** (`inserted_new`/`matched_existing`), e quantas **matriculariam** vs **já matriculadas**
(`enroll_preview_new`/`enroll_preview_skip`). Todo o dedup (contra a base e por pessoa) é feito no servidor.

### 5. (Opcional) Enriquecer
Mesma pergunta simples da criação: *"quer que eu busque cargo/empresa dessas pessoas pra personalizar melhor?"*
Se sim, siga `enriquecimento-people.md`: **simular** (`dry_run`, custo zero) → **dizer o custo em créditos e
pedir o "sim"** → rodar. Aponte para o **rótulo do lote NOVO**, para não re-processar quem já entrou antes.
⚠️ Enriquecimento **gasta dinheiro** — nunca rode o real sem a confirmação.

### 6. Confirmar a matrícula
O `process` do passo 4 já foi a simulação (dry-run: inseriu os leads novos e mostrou quantos matriculariam).
Para efetivar, chame **`confirm`** no endpoint — é o enroll REAL. **Relate** `enrolled` (matriculados); o dedup
por pessoa do servidor já pulou quem estava repetido / já matriculado (é **nesta skill** que lote sobreposto
mais acontece, então costuma haver gente pulada: diga sempre).
> ⚠️ Se a campanha está no ar, é aqui que começa a enviar — a confirmação do passo 3 vale para isto.
> Só chame o `confirm` depois do "sim" explícito do usuário.

### 7. Atualizar o painel + recapitular
Atualize a contagem de pessoas no painel de governança e registre o lote (bastidor: consulte a base). Recapitule
em português: quantas entraram, quantas foram puladas, e se a campanha está enviando agora ou parada.
