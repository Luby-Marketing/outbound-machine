---
name: criar-campanha-outbound
description: >-
  Cria uma campanha NOVA na Outbound Machine da Luby (motor ob_*, Supabase nearsmart pbvjsixlqnuzcnqahbxu) —
  e-mail, LinkedIn ou multicanal — de ponta a ponta: campanha, remetentes, cadência, copy e leads (CSV).
  USE SEMPRE que o usuário quiser montar, criar, configurar ou lançar uma campanha de outbound / prospecção /
  cold outreach no motor ob_*, mesmo sem dizer "ob_*" — "criar campanha", "nova campanha de e-mail/LinkedIn",
  "montar uma sequência de prospecção", "lançar um outbound", "quero prospectar essa lista". Monta também os
  toques de aquecimento no LinkedIn — visitar o perfil, curtir um post e comentar um post — na cadência da
  campanha ("campanha que comenta nos posts", "quero curtir e comentar antes do convite"), que só existem em
  campanha NOVA e cujo comentário é público e permanente. Para ADICIONAR leads
  a uma campanha existente use adicionar-leads-campanha; para VER status use status-campanha-outbound. NÃO para a
  Talent Pool ao vivo nem para lemlist/Resend broadcast.
---

# Criar campanha na Outbound Machine (`ob_*`)

## Antes de começar (obrigatório)
1. **Carregue a skill-base `motor-outbound-base`** (Skill tool) — ela traz o contrato do motor, as receitas SQL,
   o guia de copy/idioma, o contrato de CSV e a **regra de linguagem com o usuário**.
2. **O usuário é NÃO-técnico, mas entende de campanha.** Siga `como-falar-com-usuario.md`: fale a língua do
   marketing e esconda a **máquina** (SQL, "dry-run", "enrollment"). Mas **NÃO esconda as decisões de negócio** —
   **mostre o valor concreto de cada detalhe** (idioma, janela com dias/horas/fuso, parar-ao-responder,
   remetentes+limites, cadência) e **pergunte**, com um default como ponto de partida. Você faz o SQL por baixo.

Aplica **ao vivo** via Supabase MCP (`execute_sql`, projeto `pbvjsixlqnuzcnqahbxu`), mas com o **modelo de
segurança**: monta tudo com a campanha **pausada**, os leads entram pausados (nada dispara), o usuário revisa a
prévia da mensagem, e **só ativa no fim**. As receitas de SQL estão na base (`sql-receitas.md`); os guardrails e
o contrato de toques, em `contrato-motor.md`.

---

## O fluxo (uma coisa de cada vez; confirme antes de escrever)

### Fase 0 — Entender a campanha
Em linguagem simples, descubra: **objetivo** (o que oferece, para quem), **canal** (e-mail, LinkedIn ou os dois),
**mercado** (EUA ou Brasil).

**Pergunte o idioma explicitamente** — não deduza. O mercado é só o **fallback** sugerido:
> "Em qual idioma as mensagens vão sair? Pelo mercado ([EUA→inglês / Brasil→português]), seria [idioma]. Mantém
> ou prefere outro?"

O idioma escolhido será gravado em **cada toque de mensagem** (o motor cai em inglês se não setar — gotcha na
base). Cheque nos bastidores (`sql-receitas.md §0`) se há quem envie no canal/mercado; se faltar, explique em
português o que falta e quem ativa.

⚠️ **Aviso de horário do LinkedIn (campanha BR com LinkedIn):** os toques de LinkedIn enviam no horário do
**mercado da conta**, não no horário da campanha. Quase todas as contas de LinkedIn ativas são do mercado **US**
(leia o mercado de cada conta em `sql-receitas.md §0`, não suponha) ⇒ numa campanha BR com conta `us`, o LinkedIn sai no
**horário comercial dos EUA (9h–19h de Nova York)**, mesmo com a copy em português; com a conta `br`, sai das 9h às
18h de São Paulo. O e-mail, sim, respeita o horário que o usuário definiu. **Diga isso e confirme** — ex.: *"Uma
coisa: esse perfil de LinkedIn é do mercado dos EUA, então os toques de LinkedIn saem no horário comercial
americano (a mensagem continua em português). O e-mail vai no horário que você escolheu. Pode ser assim?"* (Só é
relevante se a campanha usa LinkedIn e o mercado é BR. Leia o mercado da conta — não suponha.)

### Fase 1 — A campanha (nasce pausada)
Peça o **nome** (ou sugira um) e **PERGUNTE QUEM É O RESPONSÁVEL** pela campanha:

> "Quem fica como responsável por essa campanha? (vai no registro, para o time saber de quem é)"

⚠️ **Nunca preencha o responsável sozinho, nem com o seu nome de skill/robô.** É o nome da PESSOA (quem está
pedindo, ou quem ela indicar — nem sempre é quem está conversando com você). Esse valor vai em
`ob_campaigns.created_by` **e** no `created_by` do registro de governança (Fase 6). Se o usuário não souber,
pergunte de novo em vez de inventar.

Para o resto, **mostre os valores concretos e pergunte** cada detalhe — não esconda atrás de "usar o padrão?".
O usuário decide, você só sugere o ponto de partida:
- **Janela de envio:** *"Envio de segunda a sexta, das 9h às 18h no horário de [Nova York (US) / São Paulo (BR)].
  Quer assim, ou prefere outros dias/horário?"* (mostre os dias, as horas e o fuso reais).
- **Parar ao responder / bounce:** *"Quando a pessoa responder, eu paro os próximos toques com ela (pra não
  parecer robô); e paro também se o e-mail voltar (endereço inválido). Mantenho assim?"*

Depois da confirmação, crie a campanha **pausada** e grave um brief do objetivo na descrição (bastidor). Receita:
`sql-receitas.md §1`. (Sem citar `stop_on_reply`/`start_hour`/etc. — mostre a decisão, não o nome do campo.)

### Fase 2 — Remetentes (o usuário escolhe)

**⚠️ SEMPRE mostre o DOMÍNIO de cada remetente.** É a informação mais importante da tabela: a **mesma pessoa**
costuma ter caixas em domínios diferentes, e o domínio é a **marca que o prospect vê** e a reputação que está
sendo usada. Uma tabela "Wagner Lopes — 10 caixas" faz o usuário escolher no escuro entre
`@lubysoftware.com` e `@nearsmarter.com`, que são empresas diferentes aos olhos de quem recebe.

Monte a tabela com `sql-receitas.md §0` (já agrupa por pessoa + domínio) — uma linha por **pessoa + domínio**:

| Remetente | Domínio (o que a pessoa vê) | Caixas | Capacidade/dia | Lê respostas? |
|---|---|---|---|---|
| Wagner Lopes | **@lubysoftware.com** | 5 | 125/dia | Sim ✅ |
| Wagner Lopes | **@nearsmarter.com** | 5 | 125/dia | Sim ✅ |

⛔ **"Lê respostas?" é palavra, não só símbolo:** escreva **"Sim ✅"** ou **"Não ⚠️"**. O ✅ sozinho carrega
sentido demais para um glifo — e essa coluna é uma decisão de negócio (ver o aviso de detecção de resposta
abaixo), não enfeite. A mesma regra vale para qualquer tabela desta skill: número e estado sempre rotulados.

E pergunte de forma que a escolha de marca fique explícita:
> "De qual identidade essa campanha deve sair? **@lubysoftware.com** (marca Luby) ou **@nearsmarter.com**
> (marca Nearsmarter)? Dá para usar mais de uma, mas o normal é manter uma só por campanha — mistura de marca
> confunde quem recebe."

Depois mostre a **capacidade somada** do que ele escolheu. Se for LinkedIn, avise que as contas são as mesmas
da Talent Pool e o limite semanal é **compartilhado** (o volume disponível é pequeno). Você vincula
(`sql-receitas.md §2`).

**⚠️ Detecção de resposta:** a consulta do §0 já traz `le_respostas` — a resposta à sequência é detectada por
**DOIS caminhos, e basta um**: o **webhook** (`email-inbound`, se o domínio tem Receiving — é o normal hoje, os 3
domínios de outbound já estão migrados) **ou** o **poller** IMAP de fallback. Caixa com `le_respostas=false`
**não detecta resposta** — quem responder **continua recebendo os próximos toques** (parece robô). Avise e deixe
decidir:
> "Atenção: a caixa X ainda não está conectada para ler respostas. Se alguém responder por ela, a sequência não
> para sozinha. Quer seguir assim mesmo ou usar outra caixa?"

Como resolver (em ordem de preferência): **(a) migrar o domínio para o webhook** — habilitar Receiving no Resend
para o domínio, apontar o MX de recebimento com prioridade 9, e inserir a linha do domínio em
`ob_inbound_domains` com `webhook_enabled=true`. Resolve TODAS as caixas do domínio de uma vez, e é o caminho
que escala. Mas mexe em **DNS**: não é coisa de fazer no meio da criação da campanha — combine com quem cuida do
domínio e siga com outra caixa enquanto isso. **(b) O caminho do poller** — senha de app no Vault como
`imappw-<email>` + `SELECT public.ob_sync_reply_mailboxes(false);` — ⚠️ **hoje NÃO resolve sozinho**: o cron do
poller (`email-reply-check`) está desligado, então a caixa aparece configurada mas ninguém lê as respostas.
Só conte com (b) se alguém religar o cron.

### Fase 3 — Cadência (ofereça um PRESET pronto)
**Não peça para o usuário "montar steps".** Ofereça um menu de cadências prontas (ver os presets em
`como-falar-com-usuario.md`) e ele escolhe uma; depois ajusta se quiser. Fale em "toques" ("convite → no dia
seguinte um agradecimento → 2 dias depois a oferta"), nunca "step 0/1/2".

Nos bastidores, monte a sequência (uma só, `sql-receitas.md §3`) com os tipos de toque do `contrato-motor.md`.
**Grave o idioma em cada toque de mensagem** conforme o mercado (`"language":"pt-BR"` ou `"en-US"` — ver gotcha
de idioma). Deixe os slugs de copy em branco por ora (é a Fase 4).

#### Fase 3b — Aquecimento: visitar o perfil, curtir e comentar (só campanha com LinkedIn)
Ofereça os três como toques da cadência, com os **nomes simples** — "visitar o perfil", "curtir um post",
"comentar um post" — e nunca com o nome técnico. Eles se combinam livremente com convite, mensagem e espera, e
dá para fazer uma campanha **só de aquecimento**, sem convite e sem mensagem.

> "Quer incluir aquecimento antes do convite? Eu posso **visitar o perfil** da pessoa, **curtir um post** dela e
> **comentar um post** dela — cada um é um toque da sequência, como o convite. Um caminho que funciona bem:
> visitar o perfil → 2 dias depois, curtir um post → 4 dias depois, comentar um post → convite. Quer assim,
> **outra ordem**, uma campanha **só de aquecimento** (sem convite e sem mensagem), ou **seguimos sem
> aquecimento**?"

⛔ **Ofereça as quatro saídas, inclusive a de só aquecimento.** Ela é permitida de propósito e é o que a
piloto usou — mas um usuário não-técnico não adivinha que existe se a pergunta só falar em "antes do convite".

⛔ **Diga o que é permanente ANTES de ele escolher** — não deixe para o resumo:
> "Um aviso antes de você decidir: **o comentário é público e permanente**. Sai assinado pela pessoa dona do
> perfil e **eu não consigo apagar depois** — só ela, à mão, pelo LinkedIn. A visita e a curtida também são
> visíveis. Por isso cada comentário passa por uma leitura da IA antes (post de luto, demissão, política e
> polêmica ficam de fora) e o volume é baixo de propósito."

Se ele topar, **cada decisão abaixo aparece com o valor concreto e uma pergunta** — nenhuma entra calada:

| Decisão | Default sugerido | Pergunte assim |
|---|---|---|
| Quais toques e em que ordem | visitar → curtir → comentar → convite | "essa ordem, ou você prefere outra?" |
| Quantos comentários e o intervalo | **até 2 comentários, com 4 dias entre eles** | "sugiro no máximo 2 comentários, com 4 dias entre um e outro — quer manter, mais, menos, ou outro intervalo?" |
| Qual reação na curtida | curtir | "curtir, ou prefere parabenizar / apoiar / amei / insightful / engraçado?" |
| Orientação de tom do comentário | nenhuma | "quer me dar alguma orientação de tom? (opcional — ex.: 'mais técnico, sem elogio') Ela **não** libera pitch, link nem menção à Luby: isso é proibido sempre." |
| Idioma dos comentários | o da campanha (Fase 0) | "os comentários saem em [idioma da campanha], igual ao resto — confirma?" |
| Perfis e limites por dia | os perfis da Fase 2, com o limite **que cada um tem hoje** (padrão do motor: 30 visitas / 15 curtidas / **8 comentários**) | "cada perfil faz até [X] visitas, [Y] curtidas e [Z] comentários **por dia, somando todas as campanhas** — é o limite da pessoa, não desta campanha. Quer baixar algum? (baixar vale para as outras campanhas dela também; subir eu não recomendo — o LinkedIn soma as curtidas com as do aquecimento que já roda)" |

⚠️ **A sugestão de 2 comentários a cada 4 dias é sugestão, não regra** — se ele quiser 1, ou 3, ou 7 dias de
intervalo, monte do jeito dele.

⚠️ **Leia o limite real de cada perfil antes de dizer o número** (`sql-receitas.md §3b (c)`, `cotas[]` do
status): os padrões do motor são 30/15/8, mas o teto é **da pessoa**, pode já ter sido baixado, e **é o mesmo
em todas as campanhas dela**.

Nos bastidores (`sql-receitas.md §3b`): grave **`language` em TODO passo de comentário** — é o idioma que o
usuário confirmou, e **sem ele o comentário não sai** (não existe fallback, diferente da mensagem). `tone_hint`
é a orientação de tom, opcional.

#### Fase 3c — Deixar a campanha pronta para os passos novos (⛔ antes de qualquer pessoa entrar)
**Só se a campanha tiver visitar / curtir / comentar.** Sem esses toques, pule esta fase inteira: a campanha não
precisa de nada disso, e ligar a chave numa campanha que não os usa não faz nada além de confundir o status.

Logo depois de gravar os toques, e **antes** de subir a lista, ligue a chave dos passos novos
(`sql-receitas.md §3b (b)`). Isto é bastidor — não anuncie a chave; se precisar dizer algo, diga
*"deixei a campanha pronta para esses toques"*.

⛔ **Ligue a chave AQUI, com a sequência montada e antes das pessoas.** O banco **não confere ordem** — ele
confere três coisas no instante do `update`: campanha pausada, **zero pessoas carregadas** e idioma em todo
passo de comentário **que já exista** (`sql-receitas.md §3b`). Por isso ligar cedo demais **passa** e não
protege nada: num passo de comentário criado *depois*, o idioma nunca é conferido. A trava de verdade é a
outra ponta — **depois que as pessoas entram, a chave não volta mais nessa campanha**, e a correção seria
começar outra do zero. Se a recusa aparecer, traduza pela tabela do `§3b (b)` e **nunca tente contornar**.

⚠️ **Se você mexer nos toques depois disso** (acrescentar um comentário, trocar o idioma), a conferência do
idioma **não roda de novo**. Antes de ativar, confira na Fase 7 que `resumo_ativacao.comentarios_sem_idioma` é
**zero** — um passo sem idioma não comenta e some do resumo.

### Fase 4 — Copy (você ESCREVE, mas MOSTRA o que vai ser gravado)

Para cada toque que manda texto, siga o fluxo do `como-falar-com-usuario.md §Copy`. O princípio: **o texto
que gera a mensagem É uma decisão do usuário, não bastidor** — ele precisa ver o artefato, não só o resultado.

1. *"Reusar uma mensagem que já existe, ou criar uma nova?"* (liste as existentes — `sql-receitas.md §4a`).
2. Se criar: *"igual para todas as pessoas, ou personalizada por pessoa (nome, empresa, cargo)?"* — sem dizer
   "template/IA". Peça o que ele quer dizer em 1–2 frases.
3. **⛔ ANTES de escrever, ofereça o caminho do usuário** (não pule — é onde entra a melhoria de prompt):
   > "Quer me mandar o **seu** texto/prompt para eu usar como base? Eu analiso, aponto o que dá para melhorar
   > e te mostro as duas versões — você escolhe com qual seguir. Ou prefere que eu escreva do zero?"
   Se ele mandar, avalie contra o checklist DSPy/GEPA do `copy-guia.md §3`, **mostre as duas versões lado a
   lado** com 1 bullet por mudança, e **deixe ele escolher**. Nunca substitua o texto dele em silêncio.
3b. **⛔ (Só toques de E-MAIL) Ofereça uma landing page como CTA — ANALISE a oferta e SUGIRA.** Antes de fechar a
   copy do e-mail, ofereça anexar uma das nossas landing pages (página de captura com formulário). **Não jogue a
   lista crua:** primeiro cruze a **oferta da campanha** (o objetivo da Fase 0) com o catálogo do mercado e
   **sugira a que melhor casa**; ofereça também listar todas. Só LPs do **mercado da campanha** (US → `landing.luby.co`,
   BR → `landing.luby.com.br`). Fluxo completo em `copy-guia.md §5`; consulta em `sql-receitas.md §4c`. Ex.:
   > "Pela sua oferta ([oferta]), a landing page que melhor encaixa como página de captura é a **[nome]** —
   > [descrição] ([link]). Quer usar essa como CTA do e-mail? Se preferir, eu **listo todas as [N] do mercado
   > [EUA/Brasil]** e você escolhe. Ou seguimos sem landing page."
   A URL escolhida entra na copy (item 4) e no registro da campanha (Fase 6). Se nenhuma casar com a oferta, diga
   e ofereça a lista completa ou seguir sem — nunca force uma LP sem relação com a oferta.
3c. **⛔ (Só toques de LinkedIn por IA) Ofereça a ANÁLISE DE PERFIL do prospect.** Se o toque é LinkedIn gerado por
   IA, ofereça calibrar a copy pelo perfil real de cada pessoa (opcional, no molde da Fase 5b):
   > "Quer que, na hora de escrever, a IA leia o **perfil e os últimos posts** de cada prospect no LinkedIn para
   > ajustar o **tom** (mais técnico ou mais business) e usar um gancho real do que a pessoa anda publicando? É
   > opcional — sem isso, a copy usa só os dados que já temos."
   - **Não** → siga normal.
   - **Sim** → (a) **costure `{profile_insights}` como Entrada no prompt** (é o ponto #1 do checklist DSPy/GEPA,
     `copy-guia.md §3`): instrua a IA a calibrar o tom pelo `{profile_insights}` e usar 1 gancho/tema real, e
     **mostre a mudança** ao usuário; (b) **grave `"profile_analysis":true` no `content` daquele toque**
     (`sql-receitas.md §3`). Explique em português simples: a leitura é **read-only e pós-aceite** (o prospect já
     aceitou a conexão), roda **uma vez por pessoa** (fica em cache) e é **só LinkedIn** por ora. Registre em
     `ob_campaign_registry.profile_analysis` na Fase 6 (governança).
4. **DIGA EM QUE MODO CAIU E POR QUÊ**, em português, e **MOSTRE O ARTEFATO** — o texto exato que vai ser
   gravado (ver `copy-guia.md §2c` para o formato de apresentação). Se você escolheu uma landing page no passo
   3b, o e-mail termina com **UM** CTA apontando para ela (template = link literal; IA = URL cravada no prompt —
   ver `copy-guia.md §5b`):
   - **Texto fixo (template):** *"Pelo que você descreveu, dá para ser um texto fixo com os dados de cada
     pessoa encaixados — sai igual para todo mundo, trocando só nome/empresa/cargo. É este:"* + o template
     **literal, com os tokens à vista** (`Oi {firstName}, ...`).
   - **Gerada por IA:** *"Pelo que você descreveu, cada mensagem vai ser escrita na hora pela IA para cada
     pessoa — não é um texto fixo. A instrução que a IA vai seguir é esta:"* + **o prompt inteiro**, seguido
     de um **exemplo do que ela produziria**.
5. **Seja honesto sobre a prévia.** Nesta fase a lista de pessoas ainda não chegou (Fase 5), então o exemplo é
   **hipotético** — diga isso: *"esse é um exemplo ilustrativo; assim que você mandar a lista eu mostro com
   uma pessoa real sua"*. A prévia com pessoa real acontece na **Fase 7**.
6. Ele aprova ou ajusta. Só então grave o slug (`sql-receitas.md §4b`) e preencha o toque.

> **Por que mostrar o prompt/template.** O usuário decide sobre a mensagem — e não dá para decidir sobre o que
> não se vê. Mostrar o artefato também deixa claro **o que muda por pessoa e o que é fixo**, que é a diferença
> prática entre os dois modos. Continue escondendo a plumbing (nome de tabela, slug, `content` jsonb).

### Fase 5 — As pessoas (CSV)
**Primeiro MOSTRE o formato esperado** — o usuário precisa ver antes de montar a planilha.

⛔ **Reproduza o BLOCO CANÔNICO de `csv-leads.md` ("Modelo para MOSTRAR"), não escreva um do seu jeito.**
Escolha o exemplo de CSV do canal DESTA campanha e mantenha os 5 bullets — em especial o de que **coluna extra
vira variável da copy** (`{gancho}`), que é a forma mais barata de personalizar e o usuário não descobre
sozinho. Ofereça o arquivo-modelo `assets/modelo-leads.csv`.

Só então **peça o arquivo** (⚠️ **SÓ CSV** — se vier Excel/.xlsx ou um LINK, peça para exportar/salvar como CSV,
é 1 clique). ⛔ **A ingestão é server-side pelo endpoint `ob-ingest-leads` — SIGA `ingestao-leads-endpoint.md`.**
NUNCA leia o arquivo para o seu contexto nem gere `INSERT` inline (estoura o "tamanho máximo da mensagem" e não
escala). Chame `create-upload` → suba o CSV → `process` (dry-run): isso insere os leads novos e devolve o
preview. **Relate em português** quantas válidas, quantas rejeitadas (linha + motivo) e quantas são novas vs
já existiam na base. A matrícula em si é o `confirm` (Fase 6), depois do enriquecimento.

#### Fase 5a — conferência contra a lista de bloqueio
**Ordem:** 5 (`process`) → **5a (aqui)** → 5b (enriquecer?) → 6 (`confirm`). ⛔ **A decisão de bloqueio tem que
vir ANTES do `confirm`** — depois dele a matrícula já existe, e a escolha do usuário chegaria tarde.

**Rode sempre, em silêncio**, logo depois do `process`: `ob_block_check_job(<job_id>)` (bastidor).

- **Zero achados → não fale nada.** Siga direto para a 5b. Não anuncie que conferiu; é ruído.
- **Com achados → carregue `bloqueio-empresas.md` e reproduza o BLOCO CANÔNICO de lá (§5).**
  ⛔ Não redija a tabela nem as opções do seu jeito — a regra mora no reference, não aqui. O bloco traz a frase
  de abertura, a tabela **Empresa · Motivo · Pessoas · Como identifiquei**, as 3 opções e o atalho
  *"quer aplicar 'tirar só desta campanha' em todas, ou decidir uma a uma?"*.

O que **não** pode mudar na hora de apresentar (o reference explica o porquê de cada um):
**tirar só desta campanha** é a **sugerida**; **ignorar e mandar mesmo assim** existe como opção e **nunca vem
sugerida**; casamento por nome aparece como *"nome parecido (pode ser homônimo)"*; motivo vazio aparece como
*não informado* — e você **diz** que isso enfraquece a decisão.

**Nunca aplique uma decisão que o usuário não escolheu.** Com a resposta dele, uma chamada de
`ob_block_apply_decision(job, block_id, decisao)` **por empresa**. No relato da fase, a frase:

> "As pessoas dessas empresas ficaram guardadas no banco, mas fora desta campanha."

⚠️ Se por algum motivo a lista tiver entrado pelo gerador offline `scripts/csv_to_ob_leads.py`, **esta
conferência não aconteceu** — diga isso ao usuário e ofereça conferir depois de subir.

#### ⛔ Fase 5b — PERGUNTA OBRIGATÓRIA: enriquecer? (não pule)
Depois de inserir os leads e **antes** de seguir para o load, **faça esta pergunta explicitamente** — é um passo
próprio, não um detalhe:

> "Quer que eu busque automaticamente **cargo, empresa e setor** dessas pessoas (via Apollo) para deixar as
> mensagens mais personalizadas? Ou seguimos só com o que veio na planilha?"

- **Não** → siga; a campanha roda 100% com os dados do CSV.
- **Sim** → leia `enriquecimento-people.md` e siga o fluxo **simular → confirmar → rodar** da edge function
  `ob-enrich-leads`. **É gasto de dinheiro: o usuário precisa aprovar o custo antes.**

**⚠️ Nunca rode o enriquecimento real sem antes mostrar o custo.** A simulação (`dry_run: true`) não gasta nada
e devolve exatamente o que você precisa dizer. Traduza para linguagem de negócio, sem JSON:

> "Dos 120 contatos: **45 já tenho enriquecidos na base** (custo zero), **60 eu buscaria no Apollo** e **15 ficam
> de fora** (sem e-mail nem LinkedIn). O custo máximo seria de **60 créditos** — e só paga pelos que forem
> encontrados. Posso rodar?"

Só com o "sim", rode com `dry_run: false`. Se a resposta vier com `reinvocar: true`, chame de novo com o mesmo
corpo (o que já foi feito não repete nem re-gasta) e avise: *"são muitos contatos, vou fazer em partes"*.

No fim, relate o resultado em português: quantos ficaram enriquecidos, quantos o Apollo não achou, e o custo
real em créditos.

Se você não fez essa pergunta, **você pulou uma etapa** — volte e faça antes do load.

### Fase 6 — Matricular e preparar (campanha ainda pausada)
A simulação já aconteceu no `process` (Fase 5): ele mostrou quantas pessoas entrariam. Para efetivar, chame
**`confirm`** no endpoint `ob-ingest-leads` (`ingestao-leads-endpoint.md`) — o enroll REAL. Como a campanha
está **pausada**, os envios ficam **parados** (a matrícula não dispara nada até você colocar no ar). **Relate**
`enrolled` e, se houver gente pulada (dedup por pessoa / já matriculada), **diga sempre** — senão parece que os
leads sumiram.

Registre a campanha no painel de governança (bastidor: `sql-receitas.md §8`), com **`created_by` = o RESPONSÁVEL
informado na Fase 1** (nome da pessoa — nunca "claude" nem nome de skill). Se a campanha anexou uma landing page
(passo 3b), grave a URL escolhida no registro (`landing_page_url`); sem LP, fica em branco.

### Fase 7 — Prévia final + colocar no ar
⛔ **Se a campanha tem visitar / curtir / comentar, a Fase 7b abaixo é OBRIGATÓRIA e vem ANTES do "sim"** — não
ative por esta fase; vá para a 7b, mostre o resumo inteiro e volte com a resposta dela.

Mostre um resumo em português (quantas pessoas, canais, cadência) e a **prévia da mensagem — POR TAMANHO da
lista** (regra completa em `copy-guia.md` › "Regras da apresentação"): **lista pequena (até ~5)** pode ser a
prévia renderizada de 1–2 leads reais ("é o que a Fulana vai receber"); **lista em massa NÃO singulariza um
prospect real** como *"isto é o que [nome] vai receber em [e-mail]"* — mostre a copy/template com os campos à
vista + 1–2 renders rotulados como **"exemplo ilustrativo (1 de N)"**, de preferência um lead completo e um com
campo faltando (é o que revela buraco na lista real). Então peça a confirmação de go-live em português claro:
> "Posso colocar a campanha no ar? A partir daí ela começa a enviar nos dias/horário que você definiu."

⛔ **Se a campanha tem algum toque de LinkedIn em modo template, confira a copy antes do "sim"** — e depois de
carregar as pessoas (Fase 6), nunca antes, porque a conferência olha quem está matriculado (a consulta está em
`sql-receitas.md §7`). Têm de vir **três números certos** — `bloqueia = 0` sozinho não prova nada:
- **`passos_template`** = o número de toques de texto fixo da campanha. Menor = algum toque sem `prompt_id` no
  `content`, e o gerador cai num prompt de IA que **reescreve** a mensagem aprovada;
- **`bloqueia = 0`**. Mais que zero = gente que receberia mensagem **vazia** (lead ligado ao cadastro `people` — o
  gerador não lê `variables` nesse caso) ou **cortada no meio** (`maior_texto` acima do `msg_char_limit`, cujo
  default é 500);
- **`tokens`** não vazio em cada passo (`passos[].tokens`). Vazio = a chave tem hífen ou texto em volta, e ela
  sairia **literal** para o prospect.

As falhas são **silenciosas**: sem erro, sem log, e a pessoa recebe o estrago. Se algum número não bate, **não
ative**: diga em português o que apareceu, corrija e confira de novo.

**Mostre os dois números ao usuário mesmo quando está tudo certo** — é uma decisão dele, não bastidor:
> "O maior texto da lista tem {maior_texto} caracteres e o limite da mensagem está em {msg_char_limit}, então todo
> mundo recebe o texto inteiro. Nenhuma mensagem sai vazia."

Só com o "sim" — **e, se a campanha tem os toques de aquecimento, só com o "sim" dado depois do resumo da Fase
7b** — ative a campanha e marque a data no painel (`sql-receitas.md §7`). Avise que, se ele não ativar,
**a campanha fica parada e não envia**. Recapitule: nome, canais, nº de pessoas, e que está no ar (ou pausada).

#### ⛔ Fase 7b — Resumo obrigatório quando a campanha tem visitar / curtir / comentar
Se a campanha tem algum desses toques, **este resumo aparece inteiro antes do "sim"**, e o "sim" do go-live é
dado **depois** dele. Nenhum caminho da conversa liga a campanha sem passar por aqui — inclusive quando o
usuário resolve uma recusa e diz um número ("pode ser 4 dias"): **um número não é o "sim"**; volte ao resumo
inteiro e pergunte de novo.

Busque os dados (bastidor, `sql-receitas.md §3b (c)`): o status dá os toques, o idioma e quantas pessoas
entraram; a prévia dá **exemplos reais**, sem publicar nada. Depois monte o bloco `RESUMO-ATIVACAO-ENGAJAMENTO`:

> **Antes de colocar no ar — leia, porque parte disso não tem volta.**
>
> | O que vai acontecer | Com que limite (por perfil, por dia) |
> |---|---|
> | Visitar o perfil | até {visita.teto} |
> | Curtir um post | até {curtida.teto} |
> | Comentar um post | até {comentario.teto} |
>
> | Item | Como ficou |
> |---|---|
> | Pessoas na campanha | {leads_carregados} |
> | Toques de aquecimento | {os toques, na ordem, em português} |
> | Perfis que fazem isso | {conta_nome de cada um} |
> | Idioma dos comentários | {idioma} |
> | Horário | horário comercial do mercado de cada perfil ({fuso}) |
>
> **O comentário é permanente.** Depois de publicado **eu não consigo apagar nem editar** — o LinkedIn não abre
> esse caminho para a gente. Quem remove é a pessoa dona do perfil que comentou, à mão, entrando no post. Eu te
> dou a lista (post, texto e quem comentou) sempre que você pedir.
>
> **A visita aparece para a pessoa.** Ela recebe a notificação de que o perfil visitou — mas se esse perfil
> estiver navegando em **modo privado**, a notificação não diz quem foi, e a visita perde o efeito. Não consigo
> checar isso daqui: quem sabe é o dono do perfil.
>
> **Exemplos reais do que sairia** (gerados agora, sobre posts reais das pessoas desta lista — **nada foi
> publicado**):
>
> | Pessoa | Post | Comentário que sairia |
> |---|---|---|
> | {lead_nome} ({empresa}) | {post_url} | "{comentario}" |
>
> **A campanha está pausada e continua pausada** até você dizer "sim". Posso colocar no ar?

Regras deste bloco, todas obrigatórias:
- ⛔ **Os limites saem do status, um por perfil — nunca de cor.** Use `cotas[].visita.teto`,
  `cotas[].curtida.teto` e `cotas[].comentario.teto` **da conta daquela campanha**. Os padrões do motor são
  30/15/8, mas o teto é **da conta** e pode ter sido baixado (a piloto roda com **5 comentários**): escrever
  "8" num resumo de campanha cujo perfil está em 5 é afirmar um número errado na única tela que autoriza um ato
  irreversível. Se os perfis tiverem tetos diferentes, mostre **uma linha por perfil**.
- **Os três parágrafos em negrito** (permanente · visita visível e modo privado · pausada até o "sim") saem
  sempre, na íntegra. Resumir um deles reprova o resumo.
- **Os exemplos são reais e no idioma da campanha.** Se vierem menos do que os 3 pedidos, diga por quê pelo
  `motivo_parada` (`sql-receitas.md §3b (c)`) — ex.: *"consegui gerar 1 exemplo agora; os perfis estão ocupados
  com os convites que já estão no ar. Quer que eu tente de novo daqui a pouco?"*. **Se não vier nenhum**, diga
  isso com todas as letras e **ofereça esperar** — nunca ative "no escuro" porque a prévia falhou.
- **Nada aqui publica.** A prévia é só leitura; se o usuário pedir "publica esse aí", explique que o comentário
  sai pela cadência, no dia do toque.
- Se `resumo_ativacao.comentarios_sem_idioma` **não** for zero, **pare**: aquele toque não comentaria. Corrija o
  idioma e refaça o resumo.

---

## Pedidos que esta skill recusa (com a saída na mesma frase)

- **"Põe esses toques na campanha X que já existe."** Não dá — e não é limitação de conversa: o banco recusa. Os
  toques de visitar/curtir/comentar entram **só em campanha nova**, montados antes de as pessoas entrarem.
  > "Nessa campanha que já está rodando eu não consigo acrescentar — o motor só aceita esses toques numa
  > campanha nova, montada antes de as pessoas entrarem. Quer que eu crie uma campanha nova com eles e carregue
  > essa mesma lista?"
- **"Apaga aquele comentário."** Não existe remoção pela integração; entregue a **lista de remoção manual**
  (`status-campanha-outbound`, bloco `COMENTARIOS-PUBLICADOS`) com o link do post, o texto exato e **o perfil
  que comentou** — só ele consegue apagar. ⛔ Nunca diga "removi", "desfiz" ou "cancelei".
- **"Pausa para tirar os comentários."** Pausar interrompe só o que ainda não aconteceu; o que já saiu
  **continua no ar**. Diga isso e ofereça a lista.
