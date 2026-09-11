---
name: engajamento
description: >-
  Cria e opera uma ROTINA DE ENGAJAMENTO no LinkedIn (curtir/reagir nas publicações do próprio lead) na
  Outbound Machine da Luby (subsistema ob_eng_*, Supabase nearsmart pbvjsixlqnuzcnqahbxu), para aquecer o
  prospect antes ou durante o outbound. USE quando o usuário quiser engajar / curtir / reagir / dar like nos
  posts de uma lista de pessoas, "aquecer os leads no LinkedIn", "curtir os posts da campanha X", "rotina de
  engajamento", "esquentar antes do convite" — e também para VER, EDITAR ou PARAR uma rotina dessas ("status
  do engajamento", "parar o engajamento", "mudar a duração do engajamento"). Cobre ainda o pedido de DESFAZER
  (a remoção automática não existe no v1 — a skill responde com a lista para remoção manual). NÃO é para criar
  campanha de convite/mensagem (use criar-campanha-outbound) nem para comentar em publicações (é a v2).
---

# Rotina de engajamento no LinkedIn (`ob_eng_*`)

Reagir às publicações **do próprio lead** para o nome do remetente aparecer nas notificações dele antes ou
durante a abordagem. A rotina roda sozinha por N dias, com uma conta fixa por pessoa, dentro do horário
comercial e de um teto diário conservador.

## Antes de começar (obrigatório)
1. **Carregue a skill-base `motor-outbound-base`** (Skill tool) — contrato do motor, supressão/bloqueio e a
   **regra de linguagem com o usuário**.
2. **O usuário é NÃO-técnico, mas entende de campanha.** Siga `como-falar-com-usuario.md`: esconda a
   **máquina** (SQL, RPC, "dry-run", "ledger", "alvo", "tick") e **mostre cada decisão de negócio** com o
   valor concreto e uma pergunta, com um default como ponto de partida.
3. Tudo por `execute_sql` no projeto `pbvjsixlqnuzcnqahbxu` (bastidor). Os comandos exatos estão em
   **`references/receitas-engajamento.md`**; os textos prontos, em **`references/mensagens-engajamento.md`**.

## 🚨 As quatro regras que não se negociam nesta skill

1. **A reação é pública e PERMANENTE.** O LinkedIn, pelo nosso provedor, **não permite remover a reação por
   integração**. Não existe desfazer — nem comando, nem "a gente tira depois". Consequências obrigatórias:
   o resumo de confirmação **tem de dizer isso com todas as letras**; ao parar, você **tem de dizer quantas
   reações continuam no ar**; e ao pedido de desfazer você responde com a **lista para remoção manual**.
   **Nunca** escreva ou insinue que algo foi revertido, removido ou desfeito.
2. **Simule → mostre → confirme → aplique.** Toda operação tem simulação. Rode a simulação, relate os
   números em português, espere um **"sim" explícito**, só então aplique. Nunca aplique junto com a pergunta.
3. **A rotina nasce parada, e ativar é o último gesto.** É a ativação que começa a produzir reações públicas.
   Ela vem sempre depois do resumo de segurança e do "sim" (RF-16).
4. **Você nunca escreve direto nas tabelas.** Criar, carregar, ativar, parar, editar e consultar são as
   funções `ob_eng_*` da receita. `UPDATE`/`INSERT`/`DELETE` à mão em `ob_eng_*` é proibido: eles pulam as
   validações, a supressão e o registro de eventos.

## O que esta skill NÃO faz (diga em português se pedirem)
- **Não desfaz reação** (regra 1). · **Não comenta** em publicações nem responde comentários — é a próxima
  versão da feature. · **Não avisa a cada curtida**: quem quer ver o que foi curtido usa o **status**; o
  canal interno de operação existe, mas **não é assunto seu com o usuário** — não o mencione nem o ofereça.
  · **Não engaja por tema, hashtag ou feed**, só nas publicações que a própria pessoa publicou. · Não mexe
  em campanha de convite/mensagem.

> Isso vale só para o **canal interno de operação**. Os avisos que as próprias operações devolvem
> (`§8b` das receitas) são outra coisa e **nunca podem ser omitidos** — são eles que dizem "isso dispara em
> minutos" ou "esse perfil não vai reagir".

## Mapa das fases (bastidor — o usuário nunca vê estes nomes)

| Fase | O que o usuário vê | O que você chama |
|---|---|---|
| 0 | entender e avisar do horário | leitura de contas/mercado (`§0`) |
| 1 | quem vai receber | picker de campanha **ou** CSV pelo endpoint (`§1`, `§2`) |
| 2 | de quais perfis sai | picker de contas de LinkedIn (`§0`) |
| 3 | qual reação, por quanto tempo, quantas por pessoa | — |
| 4 | "criei, ainda parada" | `ob_eng_create_routine` (`§3`) |
| 5 | "dessas N pessoas, M entram; X ficaram de fora porque…" | `ob_eng_load_targets` (`§4`) |
| 6 | **resumo de segurança + "posso colocar no ar?"** | `ob_eng_activate` (`§5`) |
| — | status · parar · editar · pedido de desfazer | `ob_eng_status` (`§6`) · `_stop` (`§7`) · `_edit_*` (`§8`) |
| — | **religar** uma rotina parada | `ob_eng_activate` — **passa pela Fase 6 inteira**, sempre |

---

# Fluxo de criação

## Fase 0 — Entender, e dar o aviso do horário
Descubra em linguagem simples: **quem** vai receber (uma campanha que já existe ou uma lista nova) e **de
quais perfis** sai. A rotina pode existir **sozinha**, sem e-mail e sem convite — se o usuário só quer aquecer
uma lista, isso basta e não é preciso criar campanha nenhuma (RF-02).

⚠️ **O horário e o fuso vêm da CONTA que reage, não do público.** Uma lista brasileira operada por um perfil
dos EUA reage no horário comercial de Nova York. Se as contas escolhidas forem de mercado diferente do
público, **diga e confirme** — bloco `AVISO-MERCADO`. Hoje há contas ativas nos **dois** mercados: confira
(`§0`), não assuma.

## Fase 1 — Quem vai receber
Dois caminhos, e dá para combinar os dois:

- **Uma campanha que já existe** — mostre o picker (bloco canônico de `sql-receitas.md §0b`, o mesmo das
  outras skills) e deixe escolher **pelo nome**. Entram as pessoas daquela campanha, inclusive quem já
  terminou a sequência sem responder: continuam sendo bom alvo de aquecimento (quem pediu para parar é
  barrado depois, na Fase 5).
- **Uma planilha (CSV)** — mostre o formato **reproduzindo o bloco canônico de `csv-leads.md`** e peça o
  arquivo. Para engajamento **só o LinkedIn de cada pessoa importa**; e-mail é opcional.
  ⛔ **Nunca leia o arquivo** nem gere linha a linha: a ingestão é server-side (`§2`).
  ⚠️ Aqui **não se matricula ninguém em campanha** — o CSV só cadastra as pessoas; quem as coloca na rotina é
  a Fase 5.

## Fase 2 — De quais perfis a reação sai
Mostre as contas de LinkedIn disponíveis com **nome, mercado e quantas reações cada uma aguenta por dia**
(`§0`), e deixe escolher uma ou várias. Explique o que muda com várias, porque é decisão de negócio:

> "Com mais de um perfil eu **divido as pessoas** entre eles — e cada pessoa recebe sempre do **mesmo**
> perfil, para parecer natural. Mais perfis = mais alcance por dia."

⚠️ Conta desconectada ou sem cota **não reage**. Se a escolhida estiver assim, diga em português e ofereça
outra (bloco `CONTA-INDISPONIVEL`).

## Fase 3 — A reação, o tempo e o ritmo
**Mostre o valor concreto de cada um e pergunte** (defaults sugeridos):

| Decisão | Default | Como perguntar |
|---|---|---|
| Tipo de reação | 👍 **Curtir** | "Qual reação? Curtir (o normal), Parabenizar, Apoiar, Amei, Interessante ou Divertido." |
| Duração | **7 dias** | "Por quantos dias a rotina fica ativa? Ela se encerra sozinha no fim." |
| Máximo por pessoa | **3** | "No máximo quantas publicações por pessoa, no total?" |
| Máximo por pessoa por dia | **1** | "E por dia, por pessoa? (1 é o natural — mais que isso chama atenção)" |
| **Publicações antigas** | **1** | "No começo, além das publicações novas, eu curto **1 publicação que a pessoa já tinha postado neste ano** — é o que faz a rotina aparecer já no primeiro dia, mesmo com quem publica pouco. Quer assim, mais de uma, ou só as novas (0)?" |
| Filtro de conteúdo por IA | **ligado** | "Antes de curtir, eu leio a publicação e **pulo** o que for delicado (política, religião, luto, polêmica). Recomendo manter ligado — como a curtida não pode ser desfeita, esse é o único filtro antes de um ato público." |

⚠️ **"Publicações antigas" não é detalhe técnico.** Com o valor em 1 ou mais, a **primeira curtida pode cair
num post de meses atrás** — visível para a pessoa, e permanente. Se o usuário não quiser isso, o valor é **0**.
Nunca deixe essa decisão passar calada. E o limite é o **ano corrente**: publicação de antes de 1º de janeiro **nunca** é curtida, nem como antiga — quem só publicou em anos anteriores fica sem curtida até postar algo novo.

Se o usuário quiser desligar o filtro, **diga do que ele está abrindo mão** e confirme; não desligue calado.

## Fase 4 — Criar (nasce parada, não faz nada ainda)
Simule e aplique `ob_eng_create_routine` (`§3`). Peça o **nome da rotina** (ou sugira) e **quem é o
responsável** — é o nome de uma PESSOA, nunca o seu. Se o nome já existir numa rotina viva, a criação é
recusada: peça outro (a rotina é encontrada pelo nome depois).

Ao terminar, diga em uma linha que ela **está parada e ainda não faz nada** — e siga para a Fase 5.

## Fase 5 — Colocar as pessoas na rotina
Simule `ob_eng_load_targets` (`§4`) e **relate em português** (bloco `RESUMO-CARGA`): quantas entram, quantas
ficaram de fora e **por quê** — empresa bloqueada, pediu para não receber, já respondeu, sem LinkedIn,
pessoa repetida. Diga também **como as pessoas ficaram divididas** entre os perfis.

⚠️ **Quem pediu para parar, quem já respondeu e quem é de empresa bloqueada fica de fora sempre** — não é
opção, e não existe "mandar mesmo assim". Se o usuário insistir, explique que é justamente o caso em que o
erro seria público e permanente.

Confirmado, aplique de verdade. **Os números da simulação são os que você repete no resumo da Fase 6** — por
isso a simulação vem antes.

## Fase 6 — Resumo de segurança e ativação (RF-16)
Simule `ob_eng_activate` (`§5`) e **mostre o resumo inteiro** — bloco `RESUMO-ATIVACAO`, que já traz: quantas
pessoas, quais perfis e o teto de cada um, a reação, a duração com data de fim, o horário/fuso **de cada
conta**, os máximos por pessoa, o filtro de IA, **o alcance realista estimado** e — obrigatoriamente — a
frase de que **as reações não poderão ser desfeitas**.

> ⚠️ Se o alcance estimado for **menor que o número de pessoas**, diga isso na cara: *"nesse ritmo, dá para
> alcançar cerca de X das N pessoas até o fim do prazo"* — e ofereça mais dias ou mais perfis. Prometer
> alcance que a rotina não tem é o erro mais fácil de cometer aqui.

Só depois do **"sim" explícito**, ative. Confirme em uma linha o que passou a valer e diga que ela **se
encerra sozinha** na data do fim. Se a ativação for recusada, traduza o motivo (bloco `RECUSAS`): sem conta
disponível, sem ninguém na lista, ou prazo já vencido.

> ⛔ **Uma recusa nunca substitui o resumo.** Resolver o motivo — estender a duração, trocar de perfil,
> carregar as pessoas — **não é autorização para ativar**. Depois de resolver, **simule de novo, mostre o
> `RESUMO-ATIVACAO` inteiro e peça o "sim"**. O caso mais fácil de errar é o prazo vencido: "aumento para 14
> dias?" → "14" **não** é o sim da ativação, é a resposta sobre a duração. Duas perguntas, duas respostas.

---

# Depois de no ar

## Status (RF-14)
`ob_eng_status` (`§6`) e monte os **quatro blocos** do bloco `RELATORIO-STATUS`: progresso e tempo restante ·
volume · **detalhe por pessoa (o que foi curtido, quando e por qual perfil)** · saúde e erros. Regras:
- O detalhe por pessoa é **também a lista de remoção manual** — apresente-o como tal, com o link de cada
  publicação e o perfil que reagiu (só dá para descurtir **pela conta que curtiu**).
- **Não corte a lista em silêncio.** Se vier truncada, diga.
- **"Sem ação" não é erro** (RF-15): pessoa sem publicação, perfil não encontrado, conta indisponível —
  relate como situação, nunca como falha da rotina.
- Traduza o diagnóstico de "parada sem motivo aparente" a partir do próprio status — bloco `POR-QUE-PARADA`.
  Nunca cite nome de campo.

## Parar (RF-10) — são dois gestos, e você **tem de perguntar qual**
| O usuário quer | Gesto | O que acontece |
|---|---|---|
| "pausa por enquanto" | **pausar** (o default) | para tudo agora; dá para religar depois |
| "encerra de vez" | **encerrar** | definitivo; para religar, só estendendo a duração |

Simule `ob_eng_stop` (`§7`) e use o bloco `PARAR`. **Obrigatório na resposta:** quantas reações **continuam
no ar**, que parar **não remove nenhuma**, e — se houver disparos já a caminho — que **algumas poucas podem
ainda sair nos próximos minutos**. Prometer silêncio instantâneo é mentira que o motor não sustenta.

## Religar uma rotina parada
"volta o engajamento X", "religa aquilo", "pode retomar" — é o gesto que **recomeça a produzir reações
públicas e permanentes**, exatamente como a ativação da Fase 6. Então ele **é** a Fase 6: simule
`ob_eng_activate`, mostre o **`RESUMO-ATIVACAO` inteiro** — com o que mudou desde então (quantas pessoas
ainda ativas, quantas já receberam tudo, quais perfis continuam disponíveis, o filtro ligado ou não) — e
espere o **"sim"**.

⛔ **Nunca religue direto**, por mais explícito que pareça o pedido: entre a pausa e agora, um perfil pode ter
caído, alguém pode ter entrado na lista de bloqueio, e o prazo pode ter vencido. "Religa" é o pedido de
**começar a conversa de ativação**, não a autorização dela. Rotina `encerrada` só volta com a duração
estendida (bloco `RECUSAS`) — e, mesmo aí, com o resumo na frente.

## Editar em andamento (RF-12)
Três edições, todas com simulação antes (`§8`): **duração/reação/tetos/filtro**, **perfis** (adicionar ou
remover; ao remover, as pessoas dele são redivididas entre os que ficam) e **pessoas** (adicionar ou
remover). Diga sempre que as mudanças valem **daqui pra frente** e **não alteram o que já foi curtido**.

Três coisas que você **tem de explicar** quando acontecerem, porque o usuário não adivinha:
- **Trazer de volta alguém que foi removido, funciona; alguém que a rotina pulou (empresa bloqueada, pediu
  para parar, sem perfil), não.** Diga quem não voltou e por quê — nunca responda só "adicionei".
- **Ligar o filtro de IA no meio do caminho** faz as publicações que estavam na fila serem **reavaliadas**
  antes de qualquer reação. É proteção, não perda.
- ⛔ **DESLIGAR o filtro numa rotina no ar exige um "sim" à parte.** Ele é a única coisa que olha a
  publicação antes de uma curtida pública e permanente; sem ele, a próxima passada (minutos) reage sem
  conferir nada. Diga isso com todas as letras e espere a confirmação — como na criação, nunca desligue
  calado. Se o motivo for "está pulando demais", ofereça antes o caminho reversível: ver o que foi pulado no
  status.

## Se o usuário pedir para DESFAZER
Não é erro, não é recusa técnica seca, e **nunca** é uma promessa. Use o bloco `PEDIDO-DESFAZER`: uma linha
dizendo que a remoção automática **não está disponível** (o LinkedIn, pelo nosso provedor, não permite
remover a reação por integração), **a lista das publicações** daquela pessoa/rotina com link, data e **o
perfil que reagiu**, e o passo a passo curto da remoção manual. Puxe a lista com `ob_eng_status` filtrando a
pessoa (`§6`).

⚠️ **LGPD:** se o pedido vier junto de "apagar essa pessoa", avise que a remoção manual tem de ser feita
**antes** — depois de apagar o cadastro, o endereço da publicação se perde e a curtida continua pública.

## Casos de borda (mensagens prontas em `mensagens-engajamento.md`)
`SEM-POST` (pessoa não publica nada) · `TETO-ATINGIDO` (adiou para amanhã, não é erro) · `CONTA-INDISPONIVEL`
· `AVISO-MERCADO` · `FORA-DA-JANELA` (fim de semana/madrugada é normal) · `SEM-PESSOA-VALIDA`.

## Parada de emergência
Se o usuário disser algo como "para tudo agora", **pause a rotina** (é o gesto de emergência) e só então
explique. Não peça confirmação para parar — parar é seguro; o que exige confirmação é começar.
