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

### 3b. ⛔ Se a campanha tem toques de aquecimento, AVISE — o consentimento não foi dado para estas pessoas

No passo 2 você descobriu os toques. Se houver **visitar o perfil**, **curtir um post** ou **comentar um post**
(a campanha tem a chave de aquecimento ligada), **não siga em silêncio.** Quem autorizou essa campanha
autorizou **para a lista de antes**; estas pessoas são outras, e um comentário é **público e permanente**,
assinado por uma pessoa real.

Mostre, antes de pedir o CSV, e peça um "sim" próprio:

> "Essa campanha tem toques de aquecimento: **{os toques, na ordem, em português}**. Isso quer dizer que, para
> cada pessoa nova que entrar:
> - **{perfil}** vai **visitar o perfil** dela, e a visita **aparece para ela**;
> - vai **curtir** e **comentar** um post dela, em **{idioma da campanha}**;
> - o **comentário é permanente** — depois de publicado **eu não consigo apagar nem editar**. Só {perfil}
>   consegue, à mão, entrando no post.
>
> Os limites por dia são do perfil, não da campanha: **{visita.teto} visitas, {curtida.teto} curtidas e
> {comentario.teto} comentários**, somando todas as campanhas.
>
> Quer seguir e incluir essas pessoas?"

Os toques e os tetos saem do status da campanha (`resumo_ativacao.passos` e `cotas`) — **nunca de cor**: o teto
é do perfil e pode ter sido baixado. ⛔ Este "sim" é **separado** do "sim" do passo 3 e do 4a: um autoriza
envio, outro o destino dos bloqueados, este o **ato público e irreversível**. Nunca junte os três numa
pergunta só.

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

### 4a. Conferência contra a lista de bloqueio
**Ordem:** 4 (`process`) → **4a (aqui)** → 5 (enriquecer) → 6 (`confirm`). ⛔ **A decisão de bloqueio tem que
vir ANTES do `confirm`.** Nesta skill a campanha pode estar **no ar**: decisão aplicada depois do `confirm`
chega **depois do primeiro e-mail** — e aí não há o que desfazer na caixa de entrada de ninguém.

**Rode sempre, em silêncio**, logo depois do `process`: `ob_block_check_job(<job_id>)` (bastidor).

- **Zero achados → não fale nada.** Siga direto para o 5. Não anuncie que conferiu.
- **Com achados → carregue `bloqueio-empresas.md` e reproduza o BLOCO CANÔNICO de lá (§5).**
  ⛔ Não redija a tabela nem as opções do seu jeito — a regra mora no reference. O bloco traz a frase de
  abertura, a tabela **Empresa · Motivo · Pessoas · Como identifiquei**, as 3 opções e o atalho
  *"quer aplicar 'tirar só desta campanha' em todas, ou decidir uma a uma?"*.

O que **não** pode mudar na apresentação: **tirar só desta campanha** é a **sugerida**; **ignorar e mandar
mesmo assim** existe como opção e **nunca vem sugerida**; casamento por nome aparece como *"nome parecido (pode
ser homônimo)"*; motivo vazio aparece como *não informado* — e você **diz** que isso enfraquece a decisão.

> ### ⛔ São confirmações separadas — nenhuma engole a outra
> | passo | o "sim" é sobre | quando existe |
> |---|---|---|
> | **3** | o **estado da campanha** — "ela já está enviando, as pessoas novas recebem em minutos" | sempre |
> | **3b** | o **ato público e irreversível** — visita visível, curtida e **comentário permanente** | só se a campanha tiver toques de aquecimento |
> | **4a** | **quem entra** — o destino de cada empresa bloqueada | se houver empresa bloqueada |
>
> Cada "sim" vale só pelo que foi perguntado: o do passo 3 **não** autoriza comentário público nem decide
> bloqueio, e o do 4a **não** autoriza envio. ⛔ **Nunca junte duas numa pergunta só** ("confirma tudo?") —
> isso faz o usuário aprovar, no mesmo "sim", coisas que ele avaliaria de formas diferentes. Todas acontecem
> **antes do `confirm`**.

**Nunca aplique uma decisão que o usuário não escolheu.** Com a resposta dele, uma chamada de
`ob_block_apply_decision(job, block_id, decisao)` **por empresa**. No relato:

> "As pessoas dessas empresas ficaram guardadas no banco, mas fora desta campanha."

⚠️ **Se a campanha está no ar, diga o que está em jogo:** sem essa decisão, as pessoas dessas empresas
começariam a receber **em minutos**. É o cenário de dano imediato — cliente ativo recebendo cold e-mail.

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
