# Guia de copy — variáveis, exemplos e qualidade de prompt

Leia isto na **Fase 4**. Aqui está (1) COMO o usuário referencia as variáveis do lead — que é **diferente
por canal e por modo**, (2) exemplos prontos de template e de prompt, e (3) o checklist de qualidade de prompt
(baseado em DSPy/GEPA) + a regra de **melhorar prompt fraco**.

---

## 1. Como setar as variáveis (a parte que confunde — deixe CLARO para o usuário)

A sintaxe do token depende do **canal + modo**. Explique isto na hora, e mostre ao usuário as variáveis
disponíveis para **os leads dele** (as colunas do CSV + as chaves de `variables`).

| Canal / modo | Sintaxe do token | Exemplo | O que existe |
|---|---|---|---|
| **LinkedIn — template** | `{campo}` (chave única) | `Oi {firstName}, vi você na {company}` | `first_name`/`firstName`, `last_name`/`lastName`, `fullName`, `email`, `company`, `title`, `linkedin_url` + **toda chave de `variables`** |
| **LinkedIn — IA** | **NÃO** use `{campo}`. O prompt recebe o lead como JSON via `{person}` | `... Contexto: {person}. Idioma {language}. Máx {char_limit} chars ...` | `{person}`/`{lead}` (JSON do lead inteiro, inclui `variables`), `{company}` (JSON), `{language}`, `{char_limit}`, `{note_limit}`, `{msg_limit}`, **`{profile_insights}`** (JSON com o digest da análise de perfil — tom/temas/ganchos reais do prospect; **vazio `{}` se a campanha não optou** — ver Fase 4 e `contrato-motor.md`) |
| **E-mail — template** (Liquid) | `{{ campo }}` (chave dupla, Liquid) | `Oi {{ firstName }}, sobre a {{ company }}...` | `firstName`, `lastName`, `company`, `title`, `email`, `senderName` + chaves de `variables`. Suporta filtros/condição: `{{ company \| default: "sua empresa" }}`, `{% if title contains "CTO" %}...{% endif %}` |
| **E-mail — IA** | **NÃO** use `{campo}`. Recebe JSON via `{person}` | `... Lead: {person}. Empresa: {company_name}. Assunto ≤ {subject_limit}, corpo ≤ {body_limit} ...` | `{person}`/`{lead}` (JSON), **`{company_name}` (texto)**, **`{company_profile}` (JSON)**, `{title}`, `{first_name}`, `{language}`, `{subject_limit}` (=`note_char_limit`), `{body_limit}` (=`msg_char_limit`) |

**A regra mental:** modo **template** = você escreve o texto e crava tokens por campo (`{firstName}` ou
`{{ firstName }}`). Modo **IA** = você escreve uma INSTRUÇÃO e o modelo recebe o lead inteiro como JSON em
`{person}`; ele decide como usar. **Nunca** misture: `{first_name}` num prompt de IA não é substituído por campo
(só `{person}`/`{company}`/`{language}`/`{char_limit}` são).

> ⚠️ **E-mail IA — nome da empresa vs. perfil da empresa (armadilha já cobrada em produção).**
> No `gen-email-copy` o **nome** e o **perfil** da empresa são chaves SEPARADAS, e o nome tem
> **precedência CSV → enriquecido**:
> - **`{company_name}`** — texto puro. É este que se usa para *chamar* a empresa na copy.
> - **`{company_profile}`** — o JSON da empresa enriquecida (setor, descrição…), só para dar contexto. Pode vir vazio.
> - **`{company}`** continua funcionando, como **alias de `{company_name}`**.
>
> Antes, um único `{company}` carregava o OBJETO enriquecido e ele **esmagava** o nome vindo do CSV — o
> valor do CSV era inalcançável mesmo com enriquecimento perfeito (num teste real saiu "Luby Smoke Test"
> em vez de "luby"). Ao escrever prompt de e-mail, **diga o nome com `{company_name}`** e use
> `{company_profile}` só como contexto.
>
> **Não vale para LinkedIn:** o `gen-li-copy` é outro motor e ainda passa `{company}` como JSON.

> ⚠️ **Prompt de e-mail NÃO deve pedir despedida/assinatura.** Quem assina é o motor: o `email-push`
> anexa a assinatura do remetente (nome + cargo de `email_senders.signature_title`) no envio, **fora do
> limite de caracteres**. O `gen-email-copy` já instrui o modelo a não assinar — se o prompt pedir
> assinatura por cima, volta o `[Your Name] [Your Position]` que apareceu no primeiro teste real.

**Sempre diga ao usuário quais chaves ele tem.** As colunas do CSV que não mapeiam para `ob_leads` viram chaves
de `variables` (ex.: uma coluna `gancho` → `{gancho}` no template, ou aparece dentro de `{person}` na IA). Antes
de escrever a copy, liste para ele: "seus leads têm: firstName, company, title + variables: gancho, cidade".

---

## 2. Exemplos prontos (ofereça ao usuário quando ele escolher CRIAR)

### 2a. Template — mensagem de LinkedIn (modo `template`)
```
template_message:
Oi {firstName}, tudo bem? Vi seu trabalho como {title} na {company} e queria trocar uma ideia rápida sobre {gancho}. Faz sentido a gente se conectar?
```
> Tokens só de campos existentes. Se um lead não tiver `{title}`, sai vazio — por isso, no modo template,
> prefira campos que TODO lead tem, ou use IA.

### 2b. Prompt — mensagem de LinkedIn (modo `ai`) — já no padrão DSPy/GEPA
```
Você é um SDR sênior da Luby escrevendo a PRIMEIRA mensagem de LinkedIn logo após a conexão ser aceita.

ENTRADAS
- lead (JSON): {person}
- empresa (JSON): {company}
- idioma: {language}

TAREFA (critérios em ordem de prioridade)
1. Personalize com UM detalhe real do lead (cargo/empresa vindos do JSON). Nunca invente fato que não está no contexto.
2. Conecte esse detalhe à proposta da Luby (squads de engenharia nearshore) em no máximo 1 frase.
3. Encerre com UMA pergunta leve, de baixo atrito (não peça reunião logo de cara).

RESTRIÇÕES
- Máximo {char_limit} caracteres. Idioma: {language}. Tom humano, direto, sem emojis.
- Escreva como engenheiro falando com engenheiro. PROIBIDO jargão de venda: "solução robusta", "escalar sua
  operação", "sinergia", "end-to-end", "best-in-class", "alavancar", "transformação digital".
- PROIBIDO travessão separando orações ("—", " - ", "–"): use ponto final ou vírgula. Hífen dentro de palavra
  composta ("full-stack") pode.
- Proibido saudação genérica ("Espero que esteja bem", "Tudo bem por aí?").
- Se um dado não estiver no contexto, OMITA A FRASE INTEIRA. Nunca deixe buraco, nunca escreva placeholder entre
  colchetes, nunca preencha com suposição nem com genérico do tipo "sua empresa".

MODOS DE FALHA (já aconteceram — não repita)
- NÃO assine e NÃO se despeça: quem assina é o sistema de envio.
- NÃO escreva "[Seu Nome]", "[Cargo]" nem nada entre colchetes.
- Chame a empresa pelo nome que veio no contexto, não por outro nome que apareça no JSON.

SAÍDA
Responda SOMENTE com JSON válido: {"first_message": "<a mensagem>"}
Sem preâmbulo, sem explicação, sem raciocínio, sem cercas de código, sem aspas em volta do JSON.

ANTES DE RESPONDER, confirme: dentro do limite de caracteres · nenhum fato fora do contexto · sem assinatura ·
sem colchetes · sem travessão · JSON puro.
```
> Para **e-mail IA**, o mesmo esqueleto, trocando a saída para `{"subject": "...", "body": "..."}` e citando
> `{subject_limit}`/`{body_limit}`. (O `gen-email-copy` já força esse formato via system message, mas peça
> explícito mesmo assim — reforça.)
> ⚠️ **No e-mail, use `{company_name}`** (texto) para NOMEAR a empresa e `{company_profile}` (JSON) só como
> contexto — ver o aviso da §1. No LinkedIn, `{company}` ainda é JSON.

### 2c. COMO APRESENTAR a copy ao usuário (mostre o artefato, não só o resultado)

Depois de escrever, **não mostre só o exemplo pronto** — mostre **o que vai ser gravado**, dizendo em que modo
caiu e por quê. Sem isso o usuário aprova algo que não viu, e não entende o que muda por pessoa.

**Se caiu em TEXTO FIXO (template):**
> Pelo que você descreveu, dá para ser um **texto fixo**: sai igual para todo mundo, encaixando os dados de
> cada pessoa. É este:
>
> ```
> Oi {firstName}, tudo bem? Vi seu trabalho como {title} na {company} e queria trocar uma ideia rápida
> sobre modernização de sistemas legados. Faz sentido conversarmos 15 minutos?
> ```
> Os campos entre chaves são trocados por pessoa. **Atenção:** quem não tiver `{title}` preenchido vai receber
> a frase com um buraco — se a sua lista for irregular nesse campo, a versão por IA se vira melhor.
> Ficou bom assim ou quer ajustar?

**Se caiu em GERADA POR IA:**
> Cada mensagem vai ser **escrita na hora para cada pessoa** — não é um texto fixo. A instrução que a IA vai
> seguir é esta:
>
> ```
> <o prompt inteiro, como vai ser gravado>
> ```
> E um exemplo do que ela produziria: *(exemplo)*
>
> Quer ajustar a instrução (tom, tamanho, o que priorizar)?

**Regras da apresentação:**
- **Mostre o artefato literal** — tokens e tudo. É o que ele está aprovando.
- **Aponte o risco do modo escolhido** (template com campo vazio; IA que varia de pessoa para pessoa).
- **Se a lista ainda não chegou**, diga que o exemplo é **ilustrativo** e prometa a prévia com pessoa real
  depois do CSV. Nunca apresente um exemplo inventado como se fosse um lead dele.
- **A prévia com lead real é POR TAMANHO da lista** — o objetivo dela é validar a **copy e a renderização**,
  não a mensagem de uma pessoa específica:
  - **Lista pequena (até ~5):** pode renderizar 1–2 leads reais e dizer "é o que a Fulana vai receber" — aqui
    a pessoa é praticamente o destinatário do teste.
  - **Lista em massa (dezenas+):** **NÃO** amostre um prospect real como *"isto é o que [nome] vai receber em
    [e-mail]"* — singularizar um contato de uma lista grande não é apropriado nem representativo (e vaza o
    dado de um terceiro). Mostre a **copy/template com os campos entre chaves à vista** + **1–2 renders
    rotulados como "exemplo ilustrativo (1 de N)"**, de preferência **um lead completo e um com campo faltando**
    (ex.: sem `{title}`), pra ver a copy na variação REAL da lista, não só no caso feliz. Sem nome/e-mail de
    prospect em destaque.
- **Não** cite slug, `prompt_configs`, `content` jsonb nem "modo ai/template" como jargão — diga
  "texto fixo" × "escrita por IA".

---

## 3. Qualidade de prompt (DSPy/GEPA) — e a regra de MELHORAR prompt fraco

Fonte: princípios de **DSPy signatures** (declarar entradas/saídas explicitamente, com nomes claros e instrução
concisa) e **GEPA** (otimização reflexiva: rodar → avaliar → refletir sobre o porquê da falha → reescrever a
instrução). Aplicado à copy, vira um checklist.

**⛔ SEMPRE OFEREÇA ao usuário trazer o texto dele** — antes de escrever do zero:
> *"Quer me mandar o **seu** texto/prompt para eu usar como base? Eu analiso, aponto o que dá para melhorar e
> te mostro as duas versões — você escolhe com qual seguir."*

Muita gente de marketing já tem a copy pronta ou um prompt favorito. Escrever por cima disso sem perguntar
desperdiça o que ele sabe do público dele. **Quando ele fornecer, avalie contra este checklist. Se falhar em
algum ponto, REESCREVA e apresente as DUAS versões lado a lado** (a dele e a melhorada), com 1 bullet por
mudança explicando o porquê (a "reflexão" do GEPA) — **e deixe ELE escolher**. Nunca substitua em silêncio:

1. **Entradas explícitas.** O prompt referencia `{person}`/`{company}`/`{language}` (o contexto real do lead)?
   Sem isso, a IA escreve genérico. — *Se faltar, injete as entradas.*
2. **Tarefa + critérios em ordem.** Diz claramente o que produzir e prioriza (personalização > CTA > tom)?
   — *Se vago, estruture em passos numerados.*
3. **Formato de saída cravado.** Exige JSON com a chave certa (`first_message` / `subject`+`body`)? — *Se não,
   adicione a linha de SAÍDA.*
4. **Restrições concretas.** Limite de caracteres ({char_limit}), idioma, tom, e **proibições** (sem emoji, sem
   saudação genérica)? — *Se abstrato ("seja profissional"), troque por regra concreta.*
5. **Anti-alucinação.** Instrui a usar SÓ o contexto e omitir o que não existe? Cold outreach que inventa fato
   queima o lead. — *Se faltar, adicione.*
6. **Concreto > adjetivo.** Menos "seja envolvente e impactante", mais "cite 1 detalhe real e faça 1 pergunta".
   Verbos ativos, specificidade. — *Reescreva adjetivos vagos em instruções acionáveis.*
7. **Proibir o ENVELOPE da saída, não só o conteúdo.** Exige *"responda SOMENTE com o JSON — sem preâmbulo, sem
   explicação, sem raciocínio, sem cercas de código (` ``` `), sem aspas em volta"*? Cravar a chave (ponto 3) não
   impede o modelo de escrever **em volta** dela. — *Se faltar, adicione a linha de proibição.*
   > 🔬 **Evidência nossa:** o `parseLoose` do `gen-li-copy` (v23) **existe** porque o LLM devolvia lixo depois do
   > objeto JSON. A defesa foi para o código; a regra nunca chegou ao prompt. Cinto e suspensório: peça no prompt
   > **e** mantenha o parser tolerante.
8. **Modos de falha conhecidos.** O prompt lista o que a IA **já errou antes** neste domínio? Um prompt otimizado
   de verdade sempre acumula uma seção dessas. — *Cole as que valem para o toque:*
   - **Não assinar / não se despedir.** Quem assina é o motor (`email-push` anexa nome + cargo). Sem essa regra a
     IA inventa `[Your Name] [Your Position] [Your Contact Information]` — **aconteceu no 1º teste real**.
   - **Nunca inventar placeholder entre colchetes** (`[empresa]`, `[cargo]`): se o dado não existe, omitir a frase.
   - **Chamar a empresa por `{company_name}`**, nunca por outro nome que apareça no contexto.
9. **Dado faltante tem regra explícita.** O prompt diz o que fazer quando um campo vem vazio (cargo, empresa,
   gancho)? — *Regra padrão: **omitir a frase inteira**, nunca deixar buraco, nunca preencher com suposição, nunca
   escrever "sua empresa" genérico.* Sem isso o modelo inventa ou trava.
10. **Checagem final antes de emitir.** Vale fechar o prompt com uma auto-verificação curta: *"Antes de responder,
   confirme: dentro do limite de caracteres · nenhum fato fora do contexto · sem assinatura · sem colchetes · JSON
   puro."* Custa 1 linha e pega os erros mais caros.
11. **Sem jargão e sem travessão no meio da frase.**
    - **Jargão proibido** — nada de "solução robusta", "escalar operação", "sinergia", "end-to-end", "best-in-class",
      "alavancar", "cutting-edge", "transformação digital". Cold outreach vira ruído quando soa a material de venda.
      *Regra: escreva como engenheiro falando com engenheiro — palavra concreta, sem palavra-ônibus.*
    - **Travessão no meio da frase proibido** (`—`, ` - `, `–`): use ponto final ou vírgula. Frase quebrada por
      travessão é **a marca registrada de texto gerado por IA** e entrega o jogo num toque frio. Hífen dentro de
      palavra composta ("full-stack") está liberado — a proibição é o travessão que separa orações.

**Como apresentar a melhoria:** mostre o prompt reescrito + um bullet curto por mudança ("adicionei limite de
caracteres", "troquei 'seja profissional' por 'sem jargão, sem emoji'", "cravei a saída JSON"). Deixe o usuário
aceitar ou ajustar. Não imponha — explique o porquê (o motor é esperto; a regra é ajudar, não engessar).

> 🧭 **De onde vieram os pontos 7–10** (e por que a lista deve crescer): são a versão manual do que o GEPA faz
> sozinho — derivar a regra a partir da **falha observada**, não do princípio conhecido a priori. Um checklist só
> a priori verifica o que já se sabe; ele **nunca descobre** o modo de falha novo. Por isso: **toda vez que a copy
> sair errada em produção e o conserto for no código, pergunte se a regra também deveria estar AQUI** — senão o
> próximo prompt nasce sem o aprendizado e o erro volta.

> Nota GEPA: o ideal é otimizar contra uma métrica com exemplos reais. Aqui não temos esse loop automático,
> então fazemos a versão manual: aplicar os princípios + pedir ao usuário 1–2 leads reais para "rodar de
> cabeça" e ver se a copy sai boa antes do go-live (a amostra da Fase 7).

### 3a. Anatomia de um prompt otimizado (a ORDEM das seções)

Prompt que passou por otimização real converge para esta estrutura — use como esqueleto ao escrever do zero:

```
ENTRADAS          → o contexto declarado, um por linha
SAÍDA (envelope)  → o que devolver E o que NÃO devolver (sem preâmbulo/explicação/cercas)
CRITÉRIOS, EM ORDEM DE PRIORIDADE → numerados: diz o que sacrificar quando não dá p/ atender tudo
ESTILO            → regras concretas, nunca adjetivo vago
CASO DIFÍCIL      → "se o dado X vier vazio/estranho, faça Y"
MODOS DE FALHA    → o que já deu errado antes
CHECAGEM FINAL    → 1 linha de auto-verificação
```
As duas que quase todo prompt manual esquece: **critérios numerados por prioridade** e **seção do caso difícil**.

⚠️ **Copie a FORMA, nunca as regras de outro domínio.** O exemplo canônico dessa anatomia
([docs do DSPy/GEPA](https://dspy.ai/getting-started/gepa-optimization/), tarefa de haiku) traz regras como
*"não use pronomes de 1ª pessoa"*, *"minimize artigos"* e *"contenção emocional"* — que **quebrariam cold
outreach**: a copy PRECISA de "eu/nós" ("I'd love to explore…"), e sem artigos o texto fica telegráfico. Aquelas
regras não são sabedoria sobre poesia: são **resíduo de uma métrica** (alguém contou sílabas, artigos e pronomes
com spaCy). Elas existem porque eram *contáveis* — e o nosso domínio não tem contador para "soa humano".

🎯 **Regra de ouro ao adicionar regra nova: mire ERRO, não ESTILO.** Erro proibido (inventar fato, assinar,
jargão, travessão) converge para qualidade. Estilo prescrito converge para **uniformidade** — e em cold outreach
mensagem que parece template é justamente o que derruba resposta. Haiku melhora quanto mais se restringe; copy
de outreach, não.

---

## 4. Idioma da copy (defina SEMPRE explícito — tem gotcha)

O idioma é decidido **por toque**, com fallbacks — e o e-mail tem uma armadilha:

| Canal | Como o idioma é escolhido |
|---|---|
| **LinkedIn** | `ob_steps.content.language` do toque → senão, mercado do sender (`li_senders.market`: `br`→pt-BR, senão en-US). Quase todas as contas ativas são `us` (leia o `market` da conta) ⇒ na maioria, default = **inglês**. |
| **E-mail** | `content.language` do toque → senão `ob_leads.variables.language` → senão **`en-US` fixo** (NÃO deriva de mercado). |

⚠️ **Gotcha do e-mail:** sem `content.language`, o e-mail sai **em inglês** mesmo numa campanha BR. Um e-mail em
português **só sai** se você setar `content.language='pt-BR'` no toque.

**Regra:** em TODO toque de mensagem (LinkedIn e e-mail), grave o idioma no `content` conforme o mercado da
campanha: US → `"language":"en-US"`, BR → `"language":"pt-BR"`. Não confie no default. Ex.:
```json
{"days":2, "prompt_id":"li-<slug>", "language":"pt-BR"}
{"prompt_id":"em-<slug>", "language":"pt-BR"}
```
Confirme o idioma com o usuário em português simples: *"As mensagens vão em português, certo?"*

---

## 5. Anexar landing page ao e-mail (CTA / ferramenta de captura) — SÓ E-MAIL

Nos toques de **e-mail**, o usuário pode anexar uma das nossas **landing pages** (páginas com formulário que
capturam o lead). O objetivo é dar um CTA concreto: em vez de "vamos conversar?", o e-mail leva a pessoa a uma
página que já explica a oferta e captura o interesse. **Isto é só para e-mail** — convite de LinkedIn é seco e
mensagem de LinkedIn fica fora deste fluxo por ora.

### 5a. Como escolher: ANALISE a oferta e SUGIRA (não jogue a lista crua)

O catálogo está em `landing_pages` (`sql-receitas.md §4c`), com `url` + `description` — a descrição já diz a
oferta de cada página. O fluxo:

1. Puxe as LPs do **mercado da campanha** (US → `landing.luby.co`; BR → `landing.luby.com.br`). **Nunca ofereça
   LP de outro mercado** — mandar um prospect dos EUA para uma página em português derruba o clique.
2. **Cruze a OFERTA da campanha** (o objetivo da Fase 0) com as descrições e **sugira a que melhor casa**:
   > "Pela sua oferta (modernização de sistemas legados), a landing page que melhor encaixa como página de
   > captura é a **Modernização de Legado** — [descrição] ([link]). Quer usar essa como CTA do e-mail? Se
   > preferir, eu **listo todas as [N] do mercado [EUA/Brasil]** e você escolhe. Ou seguimos sem landing page."
3. Se ele pedir a lista, mostre em português (nome/descrição + link), e deixe escolher **uma**.
4. **Se nenhuma LP casa** com a oferta, diga isso — ofereça a lista completa ou seguir sem. Nunca force uma LP
   que não tem a ver com a oferta só para ter um link.
5. Guarde a URL escolhida: ela entra na copy (abaixo) e no registro da campanha (`sql-receitas.md §8`,
   `landing_page_url`).

### 5b. Como costurar a URL na copy

A LP vira **UM** CTA claro no e-mail — nunca vários links, nunca o mesmo link repetido no corpo todo.

- **Texto fixo (template Liquid):** a URL é **literal** (não é token). Acrescente um parágrafo curto de CTA, ex.:
  ```html
  <p>Se fizer sentido, veja como fazemos: <a href="https://landing.luby.co/loan_servicing/">nossa página de loan servicing para credores</a>.</p>
  ```
- **Gerada por IA (`gen-email-copy`):** inclua a URL **no prompt** e crave a regra de CTA:
  ```
  CTA
  - Termine com UM convite claro para acessar esta página: <URL_DA_LP>
  - Use a URL EXATAMENTE como está. Nunca invente outra URL nem outro caminho.
  - Um único link no e-mail. Não repita o link no meio do texto.
  ```
  Mantém as demais regras da §3 (sem jargão, sem travessão, sem assinatura — quem assina é o motor).

### 5c. Regras

- **Uma CTA por e-mail**, apontando para a LP escolhida.
- **Link honesto:** a página existe e é do assunto — o texto do link descreve o que ela é, sem promessa que a
  página não cumpre.
- **Mercado certo:** só LP do `market` da campanha (US × BR).
- **URL limpa** por padrão (a própria página captura pelo formulário). *Opcional, se o usuário pedir rastreio:*
  dá para anexar `?utm_source=outbound&utm_campaign=<slug>` para atribuir no `contacts_landings` — não é o default.
- **Onde fica registrado:** a URL escolhida vai para `ob_campaign_registry.landing_page_url` na Fase 6.
