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

- [x] 9.1 Conferir o terreno no dia: contas ativas, campanhas no ar por conta, teto disponível, janela, o `notify=false`
  no `lookup` publicado, e qual freio impede o envio sem impedir a criação do rascunho.
- [x] 9.2 Rodar o piloto **pela skill**, do `/gerar-campanha-conexoes` até a campanha `paused`, registrando cada
  parada e cada "sim".
- [x] 9.3 **E2E byte a byte, parte 1:** fixture do `gen-li-copy` sobre `li_outbox` de teste, md5 por pessoa e por
  toque, zero envio.
- [x] 9.4 **E2E byte a byte, parte 2:** um toque real para destinatário interno consentido, até
  `connection_sent_at`, com o texto conferido por md5 na ponta.
- [~] 9.5 Go-live: ativar com o "sim", acompanhar os primeiros envios, conferir em `/campanha-status` e em
  `ob_campaign_funnel`.
- [x] 9.6 Medir as metas do PRD pela matriz, com os números reais, e escrever o que ficou abaixo e por quê.
- [~] 9.7 Publicar o plugin (merge + `marketplace update`) e conferir numa sessão nova.
- [x] 9.8 Purga de LGPD, fechamento das pendências e registro final (`INDEX.md`, `conexoes/README.md`,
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

- [x] **Testes unitários** — não se aplica (nenhum código novo); rerrodar as suítes das tarefas 1.0–8.0 do arquivo,
  com o md5 impresso, e registrar o placar.
- [x] **Testes de integração** — a rodada inteira na infraestrutura real, com `ob_cx_events` como trilha e
  `net._http_response` auditado em **forma**; `cron.job_run_details` provando que o cron colheu e que não colidiu com
  o `ob_tick`.
- [~] **Testes E2E** — o piloto do RF-34 (9.2–9.5), com as duas partes da prova byte a byte e o go-live acompanhado.

## Arquivos relevantes

- `techspec.md` § "Abordagem de testes → Testes E2E" · § "Riscos conhecidos".
- `prd.md` § "Objetivos" — as oito metas; `tasks.md` § "Matriz metas → onde se medem".
- `revisao-do-plano.md` — C4 (a prova inexecutável) e a seção de metas.
- `../../fase2/edge-functions/unipile-push/index.ts` — a ação `lookup` e o `notify=false` a conferir no publicado.
- `../../../engajamento/tasks/prd-comentarios-linkedin/10_task.md` — o modelo de go-live.
- **Criados (proposta):** `../../024_ob_cx_e2e.test.sql` · `../../PILOTO-conexoes.md` (números e ressalvas).

## Status

**Executada em 16–20/10/2026 — com o go-live NÃO feito, por decisão da dona, e o merge do plugin pendente (gesto dela).**
Registro completo em [`../../PILOTO-conexoes.md`](../../PILOTO-conexoes.md); contratos `CX-77`–`CX-80` no
[`../../README.md`](../../README.md).

- **9.1 ✅** Conta da dona `br`, cap 40, nenhuma campanha ativa nela; `notify=false` no `lookup` **publicado** (`unipile-push`
  v34); o freio lido no `ob_tick` (md5 `c2445bab…`): a cota é conferida **depois** do rascunho e do texto (CX-77). Correção ao
  texto desta tarefa: a verdade do envio de **mensagem** é `li_outbox_steps.sent_at`, não `connection_sent_at` (CX-78).
- **9.2 ✅** Rodada `e57624d3` pela skill (receitas e blocos da branch) até a campanha **`0ef9752f…` pausada**, cada "sim" registrado
  com o nome que a dona deu. Rede inteira lida em 25 min por US$ 5,17; nota máxima 40 (dívida de calibração); corte 25; 5 → 4
  pessoas com texto.
- **9.3 ✅** `gen-li-copy` publicado sobre os 4, sem envio: **8/8** `md5(body_text)` = `copy_md5` da aprovação (CX-79). Freio
  trocado de "cap 0 + ativar" para "não ativar" pela decisão de 19/10.
- **9.4 ✅** Envio real ao Wagner Lopes (interno, consentido), campanha-teste `b967938c…`: `sent` em 19/10 13:52:09 UTC com o md5
  aprovado; respondido às 13:59:59 e parado pelo parar-ao-responder (CX-80). O texto **como o LinkedIn guardou** não foi lido
  (não há rota de leitura no motor); a resposta na mesma conversa é a confirmação da ponta.
- **9.5 [~]** **Não feito: a dona não quis mensagem real às pessoas do piloto.** Campanha arquivada, nunca ativa. RF-31 conferido
  (as duas campanhas em `ob_campaign_funnel`); achado do motor: o funil nunca conta resposta.
- **9.6 ✅** Metas medidas com número, e as que não fecharam como ressalva (resposta não mensurável → rodada seguinte ≥ 100
  mensagens; 60% sem ajuste distorcido pelo corte escolhido para chegar a 5; tempo humano não medido).
- **9.7 [~]** Branch commitada e PR aberto; **o merge e o `/plugin marketplace update` numa sessão nova são da dona** (o modo
  automático barra `gh pr merge` e push em `main`). Na máquina dela o plugin instalado ainda é o **0.3.0** do cache.
- **9.8 ✅** Storage `lead-imports/conexoes/` vazio; nenhuma coluna `ob_cx_*` com payload cru (experiência e formação reduzidas, a
  `source` do cartão só com contadores); onde o dado mora e por quanto tempo, no `PILOTO`; procedimento de esquecer a pessoa
  escrito ([`LGPD-esquecer-pessoa.sql`](../../LGPD-esquecer-pessoa.sql), não rodado). A sonda `ob-probe-conexoes` não existe
  mais; **`ob-cx-probe-apify` segue publicada** (v2, 410) — apagar pelo painel; `002_ob_copy_fixa_guard.sql` segue **dívida viva**
  (escrito, não instalado; a camada real é a skill e o `ob_cx_activate`).
- **Testes:** unitários — as 14 suítes SQL e as 7 Node rodaram de novo do arquivo, todas verdes (md5 do banco = disco), depois de
  ajustar `004`/`005` (fixture anterior à CHECK de copy da 6.0) e `030` (3 funções de outra frente); `004…apagamento` segue só pelo
  SQL Editor. Integração — `cron.job_run_details` sem colisão, `net._http_response` em forma. E2E **[~]** — as duas partes da prova
  fecharam; o go-live, não (decisão).

**Feito com o "sim" da dona depois do review (20/10):** as 4 matrículas da piloto encerradas (`expired`, review M3), a rodada
`e57624d3` **abortada** (libera as 4 pessoas para uma rodada futura da mesma oferta), a campanha-teste do Wagner **arquivada**.
Review: [`09_task_review.md`](09_task_review.md) — mudanças solicitadas, tratadas (seção "Tratamento" lá).

**Pendências da dona:** merge do PR + `/plugin marketplace update` numa sessão nova; apagar `ob-cx-probe-apify` pelo painel; rodar
`004…apagamento` no SQL Editor; apagar as planilhas em `Downloads` e no Drive.
