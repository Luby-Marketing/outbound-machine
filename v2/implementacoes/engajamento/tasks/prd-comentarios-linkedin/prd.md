# Documento de Requisitos do Produto (PRD)
## Comentários no LinkedIn — v2 da Rotina de Engajamento

> **Nota de escopo:** este PRD cobre a **v2** — **comentar publicações de leads**. O **v1 (curtir/reagir)** tem PRD próprio em `../prd-engajamento-linkedin/prd.md` e **continua valendo integralmente**: alvo, contas, rodízio, janela, supressões, parar, editar, status e pt-BR não se repetem aqui. Os requisitos **começam em RF-18**, continuando a numeração do v1 (que vai até RF-17), para não quebrar o mapa RF→tarefa.

## Visão Geral

A rotina do v1 entrega **presença**: o nome do remetente aparece nas notificações do lead pela reação. Presença cria familiaridade, mas não cria conversa. **Comentar é o toque orgânico de maior sinal do LinkedIn** — é público, aparece para a rede do lead e é a única ação de engajamento que o lead pode responder.

É também a de maior risco, por dois motivos que mandam neste documento:

1. **Comentário publicado é permanente.** A instância Unipile do motor **não expõe rota de apagar nem de editar comentário** — a mesma limitação que tirou o desfazer do v1. O que sair, sai para valer, no post do lead, assinado por uma pessoa real da Luby.
2. **O LinkedIn pune comentário mais do que curtida.** Estimativas de mercado apontam restrição temporária a partir de ~30/dia, e a mesma conta ainda envia convite e mensagem do outbound.

A v2 adiciona **comentar** como um **modo da rotina que já existe**, na mesma skill `/engajamento`, em pt-BR e sem SQL. Não é processo paralelo: mesma rotina, mesma fila, mesma janela, mesmas supressões e mesmo status — com uma ação a mais, uma triagem de IA na frente e um teto próprio, deliberadamente baixo.

## Objetivos

**Métrica principal:** **resposta do lead na thread** — proporção de leads comentados que responderam ao nosso comentário. É o que separa comentário de curtida: curtida é presença, comentário é conversa.

Metas mensuráveis (alvos iniciais, a calibrar com dado real):

- **≥ 8%** dos leads comentados respondem à thread.
- **0 contas** restringidas ou bloqueadas atribuíveis a comentário.
- **100%** dos comentários dentro do teto diário por conta, da janela comercial e das regras de conteúdo (RF-28).
- **0 comentários** em publicação com impedimento duro.
- **Aproveitamento da triagem entre 40% e 80%** dos posts analisados. Fora dessa faixa, ou os critérios estão frouxos, ou apertados a ponto de a rotina não entregar.
- **100% de rastreabilidade:** todo comentário fica registrado com a publicação, o **texto exato** e a conta. Sem isso não há remoção manual nem auditoria.

**Meta de negócio:** transformar engajamento em conversa — elevar aceite de convite e resposta de mensagem nos leads comentados, contra os que só receberam reação (medição formal de *uplift* fica para fase posterior, como no v1).

## Histórias de Usuário

**Primária:** operador de growth/marketing (não-técnico), o mesmo do v1.
**Secundárias:** líder de growth; e o **dono da conta** (Talent Specialist), que no v2 deixa de ser quem "curte" e passa a ser **quem assina um texto público**.

- Como **operador**, quero escolher na criação se a rotina vai **só reagir, só comentar, ou reagir e comentar**, para calibrar a intensidade por audiência.
- Como **operador**, quero que a IA **descarte sozinha** os posts em que um comentário seria constrangedor, e quero **ver esses descartes com o motivo**, para não ler post a post e ainda confiar no critério.
- Como **operador**, quero **ver antes de ativar** exemplos reais do comentário que a rotina vai publicar, para não descobrir o tom depois que ele virou público.
- Como **operador**, quero **saber na hora quando um lead responde** nosso comentário, para entrar na conversa enquanto está quente.
- Como **dono da conta**, quero um **teto bem abaixo do limite do LinkedIn** e **separado** do de convites e mensagens, para o engajamento não comer a cota que sustenta o outbound.
- Como **dono da conta**, quero que **nada saia no meu nome** em post de luto, demissão, política, religião ou processo judicial.
- Como **líder de growth**, quero o comentário **no mesmo status e relatório** dos demais toques, para ler um número só.

**Casos de borda:** post sem texto; idioma não identificado; comentários desabilitados; repost sem texto próprio; lead que já recebeu os 2 comentários; conta no teto do dia; comentário que depois se mostra inadequado (não há como apagar); lead que responde semanas depois.

## Principais funcionalidades

Cinco blocos. Tudo o que o v1 define (RF-01 a RF-17) continua valendo e não é repetido.

### Modo e alcance

**RF-18** — Na criação, a rotina define seu **modo de engajamento**: `só reagir` (comportamento do v1, padrão), `só comentar` ou `reagir e comentar`. O modo é editável na rotina em andamento e vale daqui pra frente.

**RF-19** — A rotina comenta apenas em **publicações autorais do lead**, **um comentário por publicação**, e **a mesma conta nunca comenta duas vezes na mesma publicação**.

**RF-20** — Um mesmo lead recebe no máximo **2 comentários na rotina inteira**, com **intervalo mínimo de 7 dias** entre eles.

**RF-21** — Teto diário de comentários **por conta**, padrão **5**, em **cota separada** das reações, convites e mensagens: nenhuma consome a cota da outra. No teto, a rotina **adia** e **nunca troca de conta** para contornar o limite (a conta por lead é fixa — RF-06).

**RF-22** — No modo `reagir e comentar`, o comentário **acompanha a reação na mesma publicação**: onde a rotina comenta, ela também reage.

### Triagem: o que pode e o que não pode receber comentário

**RF-23** — Antes de comentar, a **IA analisa a publicação e decide se ela é comentável**. Sem análise não há comentário.

**RF-24** — **Impedimentos**, em quatro famílias, classificadas em **duras** e **leves**:

| Família | O que é | Classe |
|---|---|---|
| **Tema sensível** | política, religião, saúde e doença, luto e falecimento, demissão e layoff, tragédia, processo judicial, denúncia, polêmica, desabafo pessoal | **duro** |
| **Regras do motor** | empresa bloqueada, lead que já respondeu, opt-out ou pedido de parada — as mesmas supressões que o outbound aplica hoje | **duro** |
| **Conteúdo não avaliável** | post só com imagem ou vídeo, texto curto demais para ter insight, idioma não identificado, conteúdo ambíguo | **leve** |
| **Contexto do post** | não é autoral do lead (repost puro), post de página de empresa, comentários desabilitados pelo autor, publicação antiga demais | **leve** |

**RF-25** — **Impedimento duro barra qualquer toque** na publicação, inclusive a reação. **Impedimento leve descarta só o comentário** e libera a reação, quando a rotina estiver em modo que reage.

**RF-26** — Toda publicação descartada é **registrada com o motivo** e aparece no status **agrupada por família**. **Descartar não é erro** (herda o RF-15): a rotina segue.

**RF-27** — **Na dúvida, não comenta.** Triagem sem decisão confiante trata a publicação como impedimento leve.

### Conteúdo do comentário

**RF-28** — O comentário **valoriza o insight ou a ideia do autor** e obedece, sem exceção:

- **uma ou duas frases**;
- **específico ao conteúdo do post** — elogio genérico é reprovado;
- **sem pitch, sem link, sem CTA, sem menção à Luby** ou a serviços;
- **sem emoji e sem hashtag**;
- **sem travessão (em dash) e sem meia-risca (en dash)**;
- **no mesmo idioma do post**.

**RF-29** — O comentário passa por **validação automática contra o RF-28 antes de ir ao ar**. Reprovou, não publica: o motivo é registrado e a publicação é descartada. A validação é **obrigatória** — não existe caminho de publicação que a contorne.

**RF-30** — O **tom padrão vem do motor** e atende qualquer rotina. Na criação, o usuário pode acrescentar uma **orientação de tom opcional**, em linguagem simples. Nunca é obrigatória e **nunca revoga o RF-28**.

### Thread: detectar, não responder

**RF-31** — Depois de comentar, a rotina **acompanha a própria thread** e registra quando o **lead responde** ao nosso comentário.

**RF-32** — A resposta do lead **gera notificação no Discord**, na mesma faixa das respostas do outbound, e aparece no status. A rotina **não responde automaticamente** — responder é do operador, à mão.

### Operação e visibilidade

**RF-33** — Comentar entra na **mesma rotina, fila e limites** do engajamento: mesma janela comercial, mesma conta fixa por lead, mesmas supressões, mesmo parar, editar e encerrar por duração. **Não existe processo paralelo.**

**RF-34** — **Comentário é irreversível.** O resumo de confirmação diz isso com todas as letras antes de ativar, e o status entrega a lista dos comentários publicados (publicação, texto e conta), que serve de **lista de remoção manual**.

**RF-35** — O resumo de confirmação de uma rotina que comenta mostra, além do RF-16, **exemplos reais do comentário** gerados sobre publicações dos leads-alvo, para o usuário ver a voz antes de ativar.

**RF-36** — Status e relatório mostram o comentário **junto dos demais toques**: quantos, em quais publicações, o texto publicado, descartes por motivo, respostas de leads e uso do teto por conta. Rotina ligada a uma campanha aparece **também no relatório dela**.

## Experiência do usuário

**Superfície:** a mesma skill `/engajamento` do plugin, em pt-BR, para um usuário não-técnico. Vale a regra de ouro do motor — **esconder a máquina, nunca esconder uma decisão de negócio**.

**Criação:** depois de alvo e contas, entra uma pergunta nova — **o que essa rotina faz**. Escolhendo comentar, o resumo de confirmação ganha três blocos: o **teto** com a comparação honesta ("5 por conta por dia, contra 80 de reação"), o **aviso de irreversibilidade** e os **exemplos de comentário** (RF-35). Só então a pergunta de ativação.

**Durante:** "status do engajamento X" traz o comentário no mesmo relatório do v1. Quando o lead responde, sai notificação no Discord, no mesmo canal e formato das respostas do outbound. **Editar e parar** são iguais ao v1: parar interrompe **apenas ações futuras**, os comentários publicados **permanecem**, e a interface diz isso.

**UI/UX e acessibilidade:** linguagem de marketing, zero jargão; toda decisão de negócio com padrão sugerido e pergunta explícita; erros claros e acionáveis. Saída **textual e estruturada**, legível em terminal, **sem depender de cor** para transmitir significado, com números e estados rotulados. O texto exato de cada comentário publicado é sempre recuperável no status — é o que permite auditar o que foi dito em nome de uma pessoa real.

## Restrições técnicas de alto nível

- **Integrações obrigatórias:** LinkedIn via **Unipile**; dados e orquestração no **Supabase (projeto nearsmart)**; operação pela skill `/engajamento` do plugin `outbound-campaigns` existente — **sem plugin novo e sem comando novo**.
- **Não existe apagar nem editar comentário.** A API do provedor cria comentário, responde em thread e lista comentários; **não remove**. Mesma limitação que tirou o desfazer do v1, e aqui mais séria: comentário é público e assinado.
- **Detecção de resposta é por verificação periódica.** Não há evento de novo comentário; a resposta do lead é descoberta consultando a thread, com latência de minutos a horas.
- **Limite do provedor:** o LinkedIn não publica limite oficial. Estimativas de mercado apontam 20 a 35/dia para contas de menor confiança e restrição temporária perto de 30/dia. O teto do produto fica **muito abaixo** de propósito e em **cota separada**.
- **Contas compartilhadas com o outbound ao vivo:** são as mesmas contas que rodam campanhas com prospects reais. Uma rotina de comentário que se comporte mal restringe uma conta que está vendendo.
- **Custo de IA por publicação:** cada post analisado consome uma chamada de modelo e cada comentário consome outra. O teto por conta e a análise única por publicação seguram o custo.
- **LGPD:** guardar o mínimo — identificador da publicação, **texto publicado**, conta, horário e motivo do descarte. O texto do **nosso comentário precisa** ser guardado (é o que publicamos em nome de alguém); o do post do lead, não.

*Detalhes de implementação (esquema, funções, agendamento, endpoints) serão tratados na Especificação Técnica.*

## Fora do escopo

- **Responder automaticamente** a comentários, nem ao lead nem a terceiros, e **comentar em threads de terceiros**. A v2 **detecta e avisa**; responder é do operador. É o principal corte frente ao pedido original, decidido em 2026-09-09.
- **Apagar ou editar comentário publicado** pelo produto — não há rota no provedor. O substituto é a lista de remoção manual do RF-34.
- **Aprovação humana comentário a comentário.** Decidido: a rotina publica automaticamente, com a triagem (RF-23 a RF-27) e a validação de conteúdo (RF-29) como rede de segurança, e os exemplos do RF-35 como calibragem antes de ativar.
- **Comentar em posts que não são de leads da rotina** — feed, hashtag, tema, páginas de empresa ou perfis de busca aberta.
- **Comentar com imagem, link, menção (@) ou enquete.**
- **Medição formal de *uplift*** entre leads comentados e não comentados.
- **Iniciar o v2 antes do v1 estar em produção.** Decidido em 2026-09-09: comentar reusa a varredura, o tick, os alertas e a skill do v1 — construir em paralelo é escrever a mesma varredura duas vezes.

*(Nota: riscos técnicos de implementação serão detalhados na Especificação Técnica.)*
