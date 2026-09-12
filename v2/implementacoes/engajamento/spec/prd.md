# Documento de Requisitos do Produto (PRD)
## Rotina de Engajamento no LinkedIn — Outbound Machine

> **Nota de escopo:** a **v2** desta feature corresponde à **fase de comentários** (comentar publicações / responder a comentários). **Este PRD é apenas do v1** (curtir/reagir) e **não cobre a v2** — a fase de comentários terá seu próprio PRD.
>
> **Alteração de escopo em 2026-09-09:** o **desfazer engajamento (RF-11) saiu do v1**. O teste real contra a API do provedor (tarefa 3.0) derrubou a premissa de viabilidade que sustentava o requisito — detalhe em *Restrições técnicas* e em *Fora do escopo*.

## Visão Geral

Convites e mensagens de outbound no LinkedIn têm aceite e resposta limitados quando o prospect nunca "viu" o remetente antes. Uma forma orgânica e de baixo risco de aquecer esse contato é **engajar nas publicações do próprio lead** (curtir/reagir): o nome do remetente passa a aparecer nas notificações do prospect, criando familiaridade antes ou durante a abordagem.

Esta feature adiciona uma **rotina de engajamento no LinkedIn** à Outbound Machine, operada pelo **plugin existente** (`outbound-campaigns`) em português, sem SQL. O usuário define o tipo de engajamento, o alvo, **uma ou mais contas**, a reação e por **quanto tempo** a rotina fica ativa; pode **editar a rotina em andamento**, **parar** e **ver o status** a qualquer momento. O alvo são leads de campanhas `ob_*`, e a rotina pode existir **sozinha** — uma "campanha só de engajamento", sem exigir e-mail nem envio de convite/mensagem.

É valiosa porque aumenta aceite e resposta reaproveitando o que já existe (contas, leads, supressão, ritmo seguro), com risco operacional baixo e controle total do usuário.

## Objetivos

**Métrica principal (v1):** cobertura + saúde — proporção de leads-alvo que receberam engajamento, dentro dos limites e sem prejudicar a conta.

Metas mensuráveis (alvos iniciais, a calibrar):
- **≥ 90%** dos leads-alvo com **pelo menos 1 engajamento** até o fim da janela.
- **0 contas** bloqueadas/suspensas atribuíveis à rotina.
- **100%** das ações dentro do teto diário por conta e da janela de horário comercial.
- **Taxa de falha de ações < 5%** (excluindo casos legítimos de "sem post").
- **Parada efetiva:** nenhuma nova ação depois de parar.
- **Rastreabilidade de 100% das reações:** toda reação executada fica no registro com o identificador do post, para que o status por lead sirva de lista de remoção manual (ver *Fora do escopo*).

**Meta de negócio:** elevar as taxas de aceite de convite e de resposta das campanhas de outbound (indicador de tendência no v1; medição formal de *uplift* fica para fase posterior).

## Histórias de Usuário

**Persona primária:** operador de growth/marketing (não-técnico) que usa o plugin.
**Personas secundárias:** líder de growth (acompanha resultados) e dono da conta de LinkedIn (Talent Specialist) por onde as ações saem.

- Como **operador**, quero **criar uma rotina de engajamento** escolhendo tipo (curtir/reagir), alvo, conta(s), reação e duração, para aquecer leads sem escrever SQL.
- Como **operador**, quero definir o alvo por **CSV e/ou por uma campanha existente**, para reaproveitar listas e audiências que já tenho.
- Como **operador**, quero escolher **uma ou várias contas** por rotina, para distribuir o engajamento mantendo **a mesma conta por lead** (mais natural).
- Como **operador**, quero que a rotina **engaje nos posts recentes e nos novos** do lead durante a janela, para manter presença ao longo do tempo.
- Como **operador**, quero **editar uma rotina em andamento** (duração, reação, contas, leads), para ajustar sem recriar do zero.
- Como **operador**, quero **parar/remover** a rotina antes do prazo e **ver o status** (progresso, volume, detalhe por lead e erros), para controlar e acompanhar.
- Como **operador/líder**, quero **ver exatamente quais publicações foram curtidas por lead**, para conseguir removê-las manualmente no LinkedIn se precisar (o desfazer automático está fora do v1).
- Como **líder de growth**, quero que **empresas bloqueadas e quem já respondeu** sejam automaticamente pulados, para não constranger contas nem clientes.
- Como **dono da conta**, quero que o engajamento respeite **horário comercial e um teto diário seguro**, para não arriscar meu perfil.

**Casos de borda:** lead sem publicações; perfil não encontrado/URL inválida; conta atingiu o teto do dia (adia); conta removida da rotina no meio (leads redistribuídos); rotina editada ou removida no meio da janela.

## Principais funcionalidades

A rotina cobre criação, alvo, a ação de reagir, janela/ritmo seguro, supressão, controle (parar/editar) e status. Requisitos funcionais (numerados):

1. **RF-01** — O usuário cria uma "rotina de engajamento" informando: nome, alvo, **conta(s) remetente(s)**, tipo de reação e **duração em dias**.
2. **RF-02** — A rotina pode existir de forma **independente** (campanha só de engajamento), sem exigir e-mail nem envio de convite/mensagem.
3. **RF-03** — O alvo é definido por **(a) upload de CSV de perfis e/ou (b) seleção dos leads de uma campanha `ob_*` existente**.
4. **RF-04** — No v1 a ação é **reação (curtida)**; a reação padrão é **like**, configurável por rotina para uma das suportadas (celebrate, support, love, insightful, funny).
5. **RF-05** — Durante a janela, a rotina engaja nas **publicações recentes** do lead **e em novas** que surgirem, respeitando um **limite máximo por lead**. **Recente = publicada no ano vigente** (a partir de 1º de janeiro, no fuso da conta que reage): publicação de ano anterior nunca é engajada, nem no início da rotina (decisão de 2026-09-11, depois do 1º dia da piloto).
6. **RF-06** — A rotina usa **uma ou mais contas**, escolhidas na criação; com várias, o **rodízio distribui os leads** e **cada lead é sempre engajado pela mesma conta**.
7. **RF-07** — Respeita um **teto diário de reações por conta**, conservador e abaixo do limite do provedor; ao atingir o teto, **adia** para o próximo período.
8. **RF-08** — As ações só ocorrem dentro da **janela de horário comercial** configurada (fuso da conta/mercado).
9. **RF-09** — **Não engaja** em leads de **empresas bloqueadas** nem em quem **já respondeu / pediu parada (opt-out)**.
10. **RF-10** — O usuário pode **parar/remover** a rotina a qualquer momento; parar interrompe **apenas ações futuras**. As reações já feitas **permanecem** — o v1 não as desfaz (ver *Fora do escopo*), e a interface tem de dizer isso com todas as letras.
11. **RF-11** — ~~Desfazer engajamento~~ — **REMOVIDO DO ESCOPO DO v1 em 2026-09-09**, porque a premissa de viabilidade que o sustentava é falsa para a instância que o motor usa (ver *Restrições técnicas* e *Fora do escopo*). **O número fica reservado e não deve ser reaproveitado** por outro requisito: ele existe em código, em migrations e em documentos de tarefa já entregues, e reciclá-lo tornaria essa rastreabilidade mentirosa.
12. **RF-12** — O usuário pode **editar uma rotina em andamento**: **duração, reação, contas (adicionar/remover) e leads (adicionar/remover)**. As edições valem **daqui pra frente** e não alteram o que já foi feito; ao remover uma conta, seus leads são **redistribuídos** entre as contas restantes.
13. **RF-13** — Ao fim da duração, a rotina **encerra automaticamente**.
14. **RF-14** — O usuário consulta o **status**, que mostra: progresso e tempo restante; volume por tipo (reações, posts, leads alcançados); **detalhe por lead (quais publicações receberam reação e quando)**; e erros/saúde da conta (falhas, leads sem posts, uso do teto). O detalhe por lead é também a **lista de remoção manual** que substitui o desfazer automático.
15. **RF-15** — Situações sem ação são tratadas **sem erro** (lead sem posts, perfil não encontrado, conta indisponível): registradas no status, sem interromper a rotina.
16. **RF-16** — Antes de ativar, o usuário vê um **resumo de confirmação** (nº de leads-alvo, conta(s), reação, duração, janela e tetos) e **confirma explicitamente**.
17. **RF-17** — Toda a operação é em **pt-BR pelo plugin**, sem exigir SQL nem conhecimento técnico.

## Experiência do usuário

**Superfície:** o plugin conversacional existente, em pt-BR, para um usuário **não-técnico**. Regra de ouro: **esconder a máquina** (tabelas, filas, "verificação periódica"), mas **nunca esconder decisões de negócio** — cada uma é apresentada com um padrão sugerido e uma pergunta explícita.

**Fluxo de criação:** disparo por comando ou linguagem natural → escolher **alvo** (CSV ou campanha) → escolher **conta(s)** → escolher **reação** e **duração** → **resumo de segurança** (janela comercial, teto por conta, quantos leads, supressões aplicadas) → **confirmação** → rotina ativa.

**Editar:** "editar o engajamento X" → alterar duração, reação, contas ou leads → confirmação; passa a valer para as próximas ações.
**Parar:** "parar o engajamento X" → nenhuma nova ação. As reações já feitas **permanecem** — a mensagem diz isso e oferece a lista do que foi curtido, por lead.
**Status:** "status do engajamento X" → relatório legível com os quatro blocos do RF-14.

**Requisitos de UI/UX e acessibilidade:**
- Linguagem simples de marketing; zero jargão técnico; mensagens de **erro claras e acionáveis**.
- **Confirmação explícita** antes de gerar engajamento real.
- **Parar é não-destrutivo** (mantém histórico e mantém as reações no ar). Como o v1 **não desfaz**, a interface **nunca** pode sugerir que parar reverte alguma coisa, nem oferecer um "desfazer" que não reverte.
- Se o usuário pedir para desfazer, a resposta honesta é dizer que **o desfazer automático não existe no v1** e entregar a lista de publicações curtidas daquele lead/rotina, para remoção manual no LinkedIn.
- Saída **textual e estruturada**, legível em terminal, sem depender de cor para transmitir significado; números e estados sempre rotulados.

## Restrições técnicas de alto nível

- **Integrações obrigatórias:** execução no LinkedIn via **Unipile**; orquestração e dados no **Supabase (projeto nearsmart)**; operação pelo **plugin `outbound-campaigns`** existente.
- **Limite do provedor:** o Unipile pratica ~**100 ações/dia por conta por tipo**, e o cap de **reações é separado** do de convites/mensagens; o teto do produto deve ficar **conservadoramente abaixo**. Segurança da conta depende do ritmo.
- **Desfazer NÃO é viável na instância que o motor usa** *(verificado contra a API real em 2026-09-09, tarefa 3.0)*. A premissa original deste PRD — "o Unipile suporta remover/descurtir reação" — **é falsa aqui**: a API v1 da instância dedicada **não expõe rota de remoção**; o host compartilhado que a tem (v2) **rejeita a chave** da instância dedicada; e o endpoint de reagir **não funciona como *toggle***. Foi por isso que o RF-11 saiu do v1.
- **Sem evento de "post novo":** o Unipile **não** oferece webhook de nova publicação → detecção por **verificação periódica**; o engajamento **não é em tempo real** (latência aceitável dentro da janela).
- **Alvo listável:** só as **publicações autoradas pelo próprio perfil** do lead são acessíveis (não o feed dele).
- **Identificador de post:** a interação tem de usar o **`social_id`** do post (`urn:li:activity:…`), não o id curto — o LinkedIn expõe vários ids para a mesma publicação e só esse é confiável.
- **Conexão:** reagir a post público **não exige** conexão de 1º grau.
- **Multiconta:** o **pacing é por conta** (cada conta com seu teto); o rodízio distribui **leads**, mantendo **1 conta fixa por lead**.
- **Compliance/segurança:** respeitar limites do LinkedIn (risco de bloqueio), **LGPD** (guardar só o necessário) e as supressões existentes (bloqueio de empresas, opt-out).
- **Reuso:** aproveitar o modelo de **janela comercial e pacing por conta** já usado nos envios.

*Detalhes de implementação (esquema, funções, agendamento, endpoints) serão tratados na Especificação Técnica.*

## Fora do escopo

- **Desfazer o engajamento — o antigo RF-11.** **Removido do v1 em 2026-09-09**, depois do teste real da tarefa 3.0 contra a API do provedor. Testadas **onze** formas de remover uma curtida que comprovadamente existia: todas as rotas `DELETE` da API v1 da instância responderam **`404` de rota inexistente**; o host compartilhado da v2, que tem a rota, respondeu **`401`** à chave da instância dedicada; e o endpoint de reagir **não é *toggle*** (repetir a reação confirma, não remove). Como o produto não pode oferecer um controle que não reverte nada, o requisito sai **inteiro** do v1 — RPC de desfazer, comando na skill e evento de ciclo de vida correspondente.
  - **O que fica no lugar:** o registro de cada reação com o identificador do post continua sendo obrigatório, então o **status por lead (RF-14) é a lista exata do que foi curtido** e a remoção é **manual, no LinkedIn**, a partir dela.
  - **O que reabre o tema:** migrar o motor para a **API v2** do Unipile, ou o provedor **habilitar a rota** na instância dedicada. Qualquer um dos dois volta como versão/PRD próprio, com o número **RF-11 reservado**.
  - **Consequência para LGPD:** como não há reversão automática, apagar um lead a pedido **remove o dado do banco mas não remove a curtida do perfil da pessoa**. A remoção manual tem de acontecer **antes** da exclusão, usando a lista do RF-14 — depois dela o identificador do post se perde.
- **Comentar** em publicações e **responder a comentários** — é a **v2** desta feature (ver nota de escopo no topo); terá **PRD próprio**, com curadoria/limites (comentário é público e de alto risco; além disso, o Unipile não documenta apagar comentário).
- Engajamento por **tema/hashtag/feed** ou em alvos que **não sejam leads** (perfis avulsos por busca aberta).
- **Atribuição / medição formal de *uplift*** de aceite e resposta (engajados vs. não engajados).
- Garantir que o lead **viu** ou **engajou de volta**, e **notificação Discord** de engajamento (o Discord segue só para respostas do outbound).

*(Nota: riscos técnicos de implementação serão detalhados na Especificação Técnica.)*
