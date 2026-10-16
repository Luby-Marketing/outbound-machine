# Tarefa 9.0: Piloto do RF-34, E2E byte a byte e go-live

## Visão geral

A rodada de verdade, conduzida pela skill, do começo ao fim: uma conta, a oferta de modernização de legado, **5
pessoas**, pt-BR, as duas revisões com "sim" explícito, campanha `paused` — e então a prova que a feature inteira
existe para dar: **`li_outbox_steps.body_text` igual byte a byte ao texto aprovado** (RF-21).

Depois dela, o go-live: ativar com o "sim" da dona, acompanhar os primeiros envios, publicar o plugin e medir as metas
do PRD.

<skills>
### Conformidade com skills

- **`outbound-campaigns:campanha-conexoes`** (a skill da 8.0) — o piloto roda **por ela**, não por SQL solto.
- **`outbound-campaigns:status-campanha-outbound`** — RF-31, a campanha no status junto das outras.
- **`verification-before-completion`** — nenhuma afirmação de "funcionou" sem a saída do comando.
</skills>

<requirements>
- **Piloto nos termos do RF-34:** uma conta (Karime Kumagai, `br`, `daily_message_cap = 40`), a oferta de legado, 5
  pessoas, idioma pt-BR, as duas planilhas revisadas à mão e dois "sim" explícitos, campanha `paused` ao fim da
  construção.
- ⚠️ **A prova byte a byte NÃO pode usar `ob_tick` em `dry_run` nem fora da janela** (C4 da revisão, correção do
  plano): em `dry_run` o tick é read-only e **não cria `li_outbox`** — sem linha, não há `body_text` para comparar; e
  campanha `paused` ou fora da janela sai antes de chegar lá. A prova tem **duas partes**:
  1. **Fixture do gerador, sem envio:** criar um `li_outbox` de teste apontando para a matrícula e chamar
     `gen-li-copy` direto com aquele `outbox_id`; comparar `li_outbox_steps.body_text` com o texto aprovado por md5,
     por pessoa e por toque. Prova a substituição e o limite sem nada sair.
  2. **Um toque real para destinatário interno**, com consentimento registrado (uma pessoa da Luby que seja conexão da
     conta), para provar a corrente inteira até `li_outbox.connection_sent_at`.
- **Antes das duas, conferir qual é o freio** (e registrar): se `daily_message_cap = 0` impede o envio **sem** impedir
  a criação do `li_outbox` — ou seja, se a reserva de cota acontece antes ou depois da criação da linha. A resposta
  muda qual freio o piloto usa, e é uma leitura do `ob_tick`, não um palpite.
- **A verdade do envio de LinkedIn é `li_outbox.connection_sent_at`** — `dispatched` no retorno do tick conta
  **lookup**, não envio.
- **Sobre a meta "0 visitas de perfil"** (decisão da dona, 14/10): o `notify` do **envio** não é problema. O que
  precisa ser `false` é a **verificação de conexão de 1º grau** — que no `unipile-push` é a ação `lookup`
  (`GET /users/{identifier}?account_id=…&notify=false`, de onde sai `network_distance`). No snapshot ela já vai com
  `notify=false`; **conferir no corpo publicado** antes do piloto, porque snapshot e publicado já divergiram neste
  repo (o `gen-li-copy` local é v29 e o publicado é v38).
- **Go-live com "sim" explícito** e parada de emergência à mão:
  `UPDATE ob_campaigns SET status='paused' WHERE id='<CAMPAIGN_ID>';`. Pausar interrompe **só o que não saiu**.
- **Não subir teto** para a rodada andar (RF-29); o teto é **dividido** com o que já está no ar.
- **Metas do PRD a medir e registrar** (ver a matriz em [`tasks.md`](./tasks.md) § "Matriz metas → onde se medem"):
  o que fechar, com o número; o que não fechar, como **ressalva escrita** — nunca arredondado para "ok". Com 5
  pessoas, a meta de resposta (≥ 20%) **não é mensurável**: dizer isso, e propor o tamanho mínimo da rodada seguinte.
- **Publicação do plugin:** merge da branch, `marketplace.json` e `/plugin marketplace update` conferido numa sessão
  nova (`0.7.0` visível, comando existindo).
- **LGPD de encerramento:** purgar a planilha e o cru do Storage, conferir que nenhum payload de ator ficou
  persistido, e registrar onde o dado da rede mora e por quanto tempo.
- **Pendências a fechar aqui:** a sonda `ob-probe-conexoes` apagada (2.7, conferir no painel) e o estado de
  `002_ob_copy_fixa_guard.sql` registrado como dívida viva — escrito, não instalado, camada real na skill.
</requirements>

## Subtarefas

- [ ] 9.1 Conferir o terreno no dia: contas ativas, campanhas no ar por conta, teto disponível, janela, o `notify=false`
  no `lookup` publicado, e qual freio impede o envio sem impedir a criação do rascunho.
- [ ] 9.2 Rodar o piloto **pela skill**, do `/gerar-campanha-conexoes` até a campanha `paused`, registrando cada
  parada e cada "sim".
- [ ] 9.3 **E2E byte a byte, parte 1:** fixture do `gen-li-copy` sobre `li_outbox` de teste, md5 por pessoa e por
  toque, zero envio.
- [ ] 9.4 **E2E byte a byte, parte 2:** um toque real para destinatário interno consentido, até
  `connection_sent_at`, com o texto conferido por md5 na ponta.
- [ ] 9.5 Go-live: ativar com o "sim", acompanhar os primeiros envios, conferir em `/campanha-status` e em
  `ob_campaign_funnel`.
- [ ] 9.6 Medir as metas do PRD pela matriz, com os números reais, e escrever o que ficou abaixo e por quê.
- [ ] 9.7 Publicar o plugin (merge + `marketplace update`) e conferir numa sessão nova.
- [ ] 9.8 Purga de LGPD, fechamento das pendências e registro final (`INDEX.md`, `conexoes/README.md`,
  `conexoes/CLAUDE.md`).

## Detalhes de implementação

Ver `techspec.md` § "Abordagem de testes → Testes E2E" e § "Riscos conhecidos". O modelo de tarefa de go-live é a 10.0
da `engajamento/`. Lições a honrar: **auditar as rodadas do E2E pelas tentativas em `query_logs`** (`%PLACAR%`,
`%ARQUIVO md5%` — placar que só sai na exceção também é prova) e desconfiar de asserção que passa por motivo errado,
que é o risco principal de um E2E.

## Critérios de sucesso

- Os 5 textos saem **idênticos por md5** ao que a dona aprovou — zero reescrita, zero truncagem, zero tradução — nas
  duas partes da prova.
- A campanha fica `paused` até o "sim", e o primeiro envio real só acontece depois dele, dentro da janela da conta.
- **Zero mensagem** para quem pediu para não ser contatado, e a verificação de 1º grau indo com `notify=false`.
- Custo total da rodada registrado e abaixo de US$ 15; tempo de ponta a ponta registrado.
- `/campanha-status` mostra a campanha como qualquer outra.
- Plugin em `0.7.0` publicado e carregando numa sessão nova; sonda apagada; nenhuma planilha nem payload cru no
  Storage.
- As metas que **não** fecharem ficam escritas como ressalva, com o número medido.

## Testes da tarefa

- [ ] **Testes unitários** — não se aplica (nenhum código novo); rerrodar as suítes das tarefas 1.0–8.0 do arquivo,
  com o md5 impresso, e registrar o placar.
- [ ] **Testes de integração** — a rodada inteira na infraestrutura real, com `ob_cx_events` como trilha e
  `net._http_response` auditado em **forma**; `cron.job_run_details` provando que o cron colheu e que não colidiu com
  o `ob_tick`.
- [ ] **Testes E2E** — o piloto do RF-34 (9.2–9.5), com as duas partes da prova byte a byte e o go-live acompanhado.

## Arquivos relevantes

- `techspec.md` § "Abordagem de testes → Testes E2E" · § "Riscos conhecidos".
- `prd.md` § "Objetivos" — as oito metas; `tasks.md` § "Matriz metas → onde se medem".
- `revisao-do-plano.md` — C4 (a prova inexecutável) e a seção de metas.
- `../../fase2/edge-functions/unipile-push/index.ts` — a ação `lookup` e o `notify=false` a conferir no publicado.
- `../../../engajamento/tasks/prd-comentarios-linkedin/10_task.md` — o modelo de go-live.
- **Criados (proposta):** `../../024_ob_cx_e2e.test.sql` · `../../PILOTO-conexoes.md` (números e ressalvas).
