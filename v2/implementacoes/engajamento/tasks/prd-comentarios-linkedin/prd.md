# Documento de Requisitos do Produto (PRD)
## Visitar, curtir e comentar como passos da cadência de campanha

> **Nota de escopo:** reescrito em 2026-09-13 numa nova direção: **visitar perfil, curtir e comentar publicações passam a ser passos da cadência de campanha**. A **rotina do v1** (`../prd-engajamento-linkedin/prd.md`) **continua como está**. Requisitos a partir do **RF-18** (o RF-11 segue reservado).
>
> **Reversão de decisão:** este PRD **reverte a decisão do v1** de não usar passos de engajamento na cadência. Esses passos hoje são **ignorados em silêncio** pelo motor, daí a conferência do RF-44.
>
> **Ajustes de 2026-09-14, depois da Especificação Técnica:** o comentário sai no **idioma definido na montagem da campanha**, não no idioma do post (RF-36 e RF-38); a janela das metas e dos passos é a **da conta** (Objetivos e RF-20); a visita em modo privado **só gera aviso**, sem trava por conta (RF-42 e Restrições).

## Visão Geral

A cadência de campanha no LinkedIn tem hoje convite e mensagem, e o aquecimento (curtir) vive numa rotina à parte, que não sabe em que ponto da cadência o lead está.

Esta feature leva **visitar perfil**, **curtir** e **comentar publicação** para dentro da cadência, ao lado de convite e mensagem, montados na criação da campanha, sem SQL. Exemplo: *visitar perfil → esperar 2 dias → comentar → esperar 2 dias → convite → se aceitar, mensagem*.

Comentar é o passo de **maior risco**: é **permanente** (a API v1 da Unipile não apaga nem edita), sai assinado por uma pessoa real da Luby, e o LinkedIn **pune comentário em volume** em contas que também rodam o outbound ao vivo. Daí triagem, validação do texto, teto próprio e piloto.

## Objetivos

**Métrica principal:** taxa de resposta do lead ao nosso comentário.

Metas iniciais, a calibrar:

- **≥ 8%** dos leads comentados respondem ao comentário.
- **0 contas** restringidas atribuíveis aos passos novos, e **100%** deles dentro do teto por conta e da **janela da conta** (o horário comercial do mercado da conta, como nos demais passos de LinkedIn).
- **0 comentários** em publicação com impedimento duro, e **100%** dos publicados aderentes ao RF-36.
- **Aproveitamento da triagem de comentário entre 40% e 80%** dos posts analisados.
- **100% de rastreabilidade:** toda visita, curtida e comentário com lead, conta, horário e, quando houver, publicação e texto; todo passo pulado com o motivo.
- **0 passos novos executados** em campanha criada antes desta feature.

**Meta de negócio:** elevar aceite de convite e resposta de mensagem nas campanhas que usam os passos novos.

## Histórias de Usuário

**Primária:** operador de growth/marketing (não-técnico). **Secundárias:** líder de growth e **dono da conta** (Talent Specialist), que passa a **assinar texto público** e **aparecer como visitante**.

- Como **operador**, quero **montar a sequência com visita, curtida e comentário**, com ou sem convite e mensagem, para prospects ou clientes ativos.
- Como **operador**, quero que a IA **descarte posts impróprios** e que passo sem post elegível **seja pulado com o motivo**.
- Como **operador**, quero **ver exemplos reais do comentário antes de ativar** e **ser avisado quando o lead responde**.
- Como **dono da conta**, quero **tetos baixos em cotas próprias** e **nada no meu nome** em post de luto, demissão, política ou polêmica.
- Como **líder de growth**, quero os passos novos **no status da campanha**, junto de convite e mensagem.

**Casos de borda:** lead sem publicações (visita acontece, curtida e comentário pulados); nenhum post elegível; perfil não encontrado; conta no teto; lead com opt-out; cliente ativo mantido na entrada; conta em modo privado; comentário inadequado já publicado.

## Principais funcionalidades

### 1. Os passos na cadência

**RF-18** — A cadência de campanha ganha três passos de LinkedIn: **visitar perfil**, **curtir publicação** e **comentar publicação**, combináveis livremente com convite, mensagem, espera e fim, **na ordem que o usuário montar**. **Quantos passos de cada tipo e o intervalo entre eles** vêm da sequência, sem trava por lead. É permitida, de propósito, **campanha só de engajamento**, sem convite nem mensagem.

**RF-19** — Os passos novos entram **só em campanhas novas**, montados na criação; **nenhuma sequência no ar muda**.

**RF-20** — Valem as regras dos demais passos de LinkedIn: janela de envio **da conta**, conta fixada na entrada do lead, parar ao responder, pausa e encerramento.

**RF-21** — **Cotas próprias por conta**, globais entre campanhas: **visita, 30 por dia**; **curtida, 15 por dia**; **comentário, 8 por dia**. Nenhum passo novo gasta convite, mensagem ou a **cota de reação da rotina de engajamento**. No teto, o passo **espera** e **nunca troca de conta**.

**RF-22** — Passo que não pode acontecer é **pulado com o motivo registrado**, e a cadência **segue para o próximo passo**, sem erro: sem publicação elegível, perfil não encontrado ou lead com opt-out (RF-32). Convite e mensagem daquele lead seguem como hoje.

### 2. Visitar perfil

**RF-23** — Abre o perfil do lead pela conta da campanha, **de forma visível ao lead**, e **não faz mais nada**.

**RF-24** — A visita não depende de publicações nem passa pela triagem.

### 3. Curtir publicação

**RF-25** — Curte a **publicação autoral elegível mais recente que aquela conta ainda não curtiu**, em nenhuma campanha ou rotina, com a reação escolhida no passo (padrão **like**, ou outra reação do v1). Segue a **triagem de curtida e a trava de ano vigente do v1** (RF-05).

**RF-26** — **Cada ação só evita repetir a si mesma**: a conta nunca curte nem comenta duas vezes a mesma publicação, mas **pode curtir e comentar a mesma publicação**.

### 4. Comentar publicação

**RF-27** — Comenta a **publicação autoral elegível mais recente que aquela conta ainda não comentou**, em nenhuma campanha, dentro da trava de ano vigente (RF-05), publicada **há no máximo 60 dias** e aprovada na triagem. Nova tentativa após falha **nunca** gera um segundo comentário na mesma publicação.

**RF-28** — Ao montar a sequência, a skill **sugere como padrão até 2 comentários, com 4 dias entre eles**, sem impor: quantidade e intervalo são decisão do usuário (RF-18).

**RF-29** — Aprovado na triagem e na validação, o comentário é **publicado automaticamente**, sem aprovação humana.

### 5. Triagem

**RF-30** — Antes de comentar, a **IA analisa a publicação e decide se ela é comentável**. Sem análise, sem comentário.

**RF-31** — **Na dúvida, não comenta.** Triagem sem decisão confiante vale como impedimento leve.

**RF-32** — **Impedimentos**, em quatro famílias:

| Família | O que é | Classe |
|---|---|---|
| **Opt-out** | pedido de parada, descadastro ou não contatar, pelas mesmas fontes da rotina de engajamento | **duro, no lead** |
| **Tema sensível** | política e eleições; guerra e geopolítica; religião; discriminação; morte, luto, tragédia e doença grave; demissão, layoff e conflito trabalhista; saúde mental; processo judicial e denúncia; crítica a empresas; polêmica; pedido de emprego e desabafo pessoal; **assunto fora do universo B2B** | **duro, no post** |
| **Conteúdo não avaliável** | só imagem ou vídeo, texto curto demais para um comentário específico, idioma não identificado, conteúdo ambíguo | **leve** |
| **Contexto do post** | divulgação de vaga de emprego, repost sem texto próprio, comentários desabilitados, publicação com mais de 60 dias | **leve** |

**Empresa bloqueada** e **lead que já respondeu** não barram passo: o bloqueio é decidido na entrada dos leads, onde o usuário pode manter clientes ativos, e a resposta segue a regra da campanha (RF-20).

**RF-33** — Efeito: **duro no lead** pula a visita, a curtida e o comentário daquele lead, e a cadência segue (RF-22); **duro no post** impede curtida e comentário naquela publicação; **leve** impede só o comentário.

**RF-34** — **A triagem de curtida do v1 nunca é afrouxada**: o que ela reprova continua reprovado.

**RF-35** — Todo descarte fica **registrado com motivo** e aparece no status **agrupado por família**, sem erro.

### 6. Conteúdo do comentário

**RF-36** — O comentário é **leve**, **valoriza o insight ou a ideia do autor** e obedece, sem exceção:
- **uma ou duas frases**;
- **específico ao conteúdo do post** (elogio genérico é reprovado);
- **sem pitch, link, CTA, menção à Luby** ou a serviços;
- **sem emoji e sem hashtag**;
- **sem travessão (em dash) e sem meia-risca (en dash)**;
- **no idioma definido para o passo na montagem da campanha**, como nos demais toques, **mesmo quando a publicação está em outra língua**.

**RF-37** — Todo comentário passa por **validação automática contra o RF-36 antes de ir ao ar**. Reprovado, **não publica**: registra o motivo e tenta a próxima publicação elegível, ou o passo é pulado (RF-22). Nada contorna a validação.

**RF-38** — O **idioma do comentário** é o da campanha, decidido pelo usuário na criação, como já acontece com os demais toques; sem idioma definido, **o comentário não sai**. O **tom padrão vem do motor**; ao montar o passo, o usuário pode dar uma **orientação de tom opcional**, que **nunca revoga o RF-36**.

### 7. Resposta, irreversibilidade e visibilidade

**RF-39** — O sistema **acompanha a thread de cada comentário por 14 dias** e registra quando o **lead responde**.

**RF-40** — A resposta **avisa no Discord**, no canal das respostas do outbound, e aparece no status. **Nunca é respondida** e **não conta como resposta para a campanha**, que segue.

**RF-41** — **Comentário é irreversível.** O status entrega a **lista dos comentários publicados** (publicação, texto exato, conta e data), que é a **lista de remoção manual**.

**RF-42** — Antes de ativar, o resumo de confirmação mostra os passos novos e seus tetos, avisa que a **visita é visível** (mas **não identifica a conta** se ela navega em modo privado) e que o **comentário é irreversível**, e traz **exemplos reais de comentário** sobre publicações dos leads carregados, no idioma da campanha, **sem publicar**.

**RF-43** — Status e relatório da campanha mostram visita, curtida e comentário **junto de convite e mensagem**: volume por tipo, comentários com texto, passos pulados e descartes por motivo, respostas a comentários e uso da cota por conta **por tipo de ação**.

### 8. Entrada em produção

**RF-44** — **Antes de ligar os passos novos**, todas as sequências são conferidas em busca de passos de visita, curtida, comentário ou resposta a comentário, que o motor hoje **aceita e ignora em silêncio**; ligados, executariam sem decisão de ninguém, então cada ocorrência exige decisão explícita. *(Em 2026-09-13, nenhuma; reconferir no dia.)*

**RF-45** — O **piloto** roda numa **campanha nova, criada pausada**, com o **teto de comentário da conta reduzido a 5 por dia**, e só é ativado depois do resumo do RF-42 e de um "sim" explícito. **Nenhuma campanha no ar muda.**

## Experiência do usuário

**Superfície:** plugin `outbound-campaigns`, em pt-BR, para usuário não-técnico: montagem em `/campanha-nova`, acompanhamento em `/campanha-status`; `/engajamento` não muda. Regra de ouro: **esconder a máquina, nunca esconder uma decisão de negócio**.

**Montar e ativar:** passos com nomes simples ("visitar o perfil", "curtir um post", "comentar um post"), cada decisão com padrão sugerido (quantidade, espera, reação, tom); o idioma do comentário é o da campanha, perguntado na criação como já é feito. A skill avisa que passo sem post elegível é pulado, cria a campanha pausada e mostra o resumo do RF-42 antes do "sim".

**Parar:** pausar interrompe **só ações futuras**; o que foi feito **permanece**, e a interface diz isso; quem pedir para apagar um comentário recebe a lista do RF-41.

**Acessibilidade:** zero jargão, erros acionáveis, saída **textual e estruturada**, **sem depender de cor**, com números e estados rotulados.

## Restrições técnicas de alto nível

- **Integrações obrigatórias:** **API v1 da Unipile**; **Supabase (projeto nearsmart)**, no motor de campanhas existente; skills existentes, **sem plugin nem comando novos**.
- **A API v1 documenta** criar e listar comentários, **visita notificada** e reação; **não** documenta apagar nem editar comentário.
- **Premissa a provar antes de construir:** comentar, ler a thread e visita notificada precisam ser confirmados **na instância real**. O teste de comentário é permanente e usa **somente os perfis de teste controlado informados pelo usuário na Especificação Técnica**.
- **Contas compartilhadas com o outbound ao vivo:** os passos novos **não podem acelerar** o envio do LinkedIn nem o ritmo de convites e mensagens. Sem limite oficial; estimativas apontam restrição de comentário perto de 30/dia.
- **O LinkedIn soma as curtidas da conta**, de rotina e de campanha: com os tetos atuais, **95 por dia** (80 + 15), abaixo do limite prático de ~100 registrado no v1. Subir qualquer teto consome essa margem.
- **Visita em modo privado** não identifica o visitante, e a API não informa esse modo: o resumo de confirmação (RF-42) **avisa** o usuário, **sem trava** por conta.
- **Resposta ao comentário** chega com atraso de minutos a horas (verificação periódica).
- **Bloqueio só na entrada**, em todos os passos: empresa bloqueada depois disso só sai pela varredura do `/bloqueio`. Na hora do passo, o opt-out dos passos novos usa mais fontes que o de convite e mensagem.
- **LGPD:** guardar o mínimo, incluindo o **texto do nosso comentário**; do post do lead, só o necessário à triagem. Remoção manual de comentário acontece **antes** de apagar um lead.

*Detalhes de implementação (esquema, funções, agendamento, endpoints) serão tratados na Especificação Técnica.*

## Fora do escopo

- **Mudanças na rotina do v1**, inclusive **limite somado** de toques entre campanha e rotina.
- **Passos novos em campanhas existentes** ou edição de sequências já criadas.
- **Tirar o lead da campanha** por impedimento num passo novo, e **conferir bloqueio na hora de qualquer passo**.
- **Travas por lead** de quantidade ou intervalo, dentro ou entre campanhas: quem define é a sequência.
- **Responder comentários** e comentar em threads de terceiros.
- **Apagar ou editar comentário**, **aprovação humana** comentário a comentário e **visita silenciosa**.
- **Condições novas** na cadência baseadas nos passos novos.
- **Comentário com imagem, link, menção (@) ou enquete**, e reagir a comentários.
- **Medição formal de *uplift***.

*(Nota: riscos técnicos de implementação serão detalhados na Especificação Técnica.)*
