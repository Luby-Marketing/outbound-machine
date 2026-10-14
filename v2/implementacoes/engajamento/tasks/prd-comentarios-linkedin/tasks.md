# Resumo das tarefas de implementação de Visitar, curtir e comentar como passos da cadência

> **Base:** [`prd.md`](./prd.md) (RF-18…RF-45) e [`techspec.md`](./techspec.md), nesta pasta.
> **Alvo:** motor de campanhas `ob_*` no Supabase `nearsmart` (`pbvjsixlqnuzcnqahbxu`), a edge nova `ob-li-engage` e as
> skills `criar-campanha-outbound` e `status-campanha-outbound` do plugin `outbound-campaigns`.
> **Arquitetura:** Supabase-native, como o resto do motor: regra de negócio em plpgsql, edge como adaptador, `pg_cron`
> e skill. Não é Clean Architecture ([`../../CLAUDE.md`](../../CLAUDE.md)).

## Tarefas

- [x] 1.0 Prova de premissa na instância real da Unipile *(2026-09-15: sete premissas provadas, parte delas no teste
  inverso decidido pela Karime; contratos #123–#126; sonda apagada; review aprovado com observações e tratado)*
- [x] 2.0 Esquema, tetos e funções base (inerte) *(2026-09-16: migrations `017`–`019` + `ob_li_review_2_0`; suítes
  56/56, 50/50 e 10/10; espaçamento fixado com a Karime em 3/5/15 min; contratos #127–#130; review tratado — o C1 era
  um furo real no RF-27, pelo patch que editava o predicado da vaga; `ob_tick` dry-run idêntico antes e depois e chave
  desligada em toda campanha. As duas decisões que ficaram para antes da 4.0 foram tomadas em 2026-09-16: decisões 4 e 5
  abaixo)*
- [x] 3.0 Opt-out com dono único e refatoração do v1 (janela de manutenção 1) *(2026-09-16: migrations `021`
  (`ob_lead_opt_out`) e `022` (a supressão do v1 chama o dono, com guarda e prova por md5); resultado idêntico linha a
  linha nos 744 leads das rotinas e nos 25.483 do banco; rotinas pausadas 12:46–13:05 UTC com autorização da Karime, sem
  nenhuma reação na janela e religadas com o mesmo resumo; suítes `021` 33/33, `022` 14/14, `020` 11/11, `019` 50/50 e
  008–014/016 verdes do arquivo, `015` não executável; contratos #131–#133; review aprovado com observações e tratado.
  Achado para a 5.0: 1 lead real tem opt-out escondido atrás de `empresa_bloqueada`)*
- [x] 4.0 Edge `ob-li-engage`: visitar, preparar, curtir, comentar e reconciliar *(2026-09-16: edge publicada **v4** =
  snapshot e inerte; migrations `023` (prompts, v1 + calibrações v2, v3, v4, v5 e v5b), `024` (trava do dia, escritor
  v2 com `li_engage_deferred`, `reconcile_miss` e carimbos) e `025` (CHECK do cache, do review); Node 136/136 com 40/40
  mutantes, `024` 52/52 (corpos reais da edge), `023` 22/22, `020` 12/12, `019` 50/50; integração HTTP sem chamada ao
  provedor nos três bloqueios; avaliação dos prompts em cinco rodadas, com todas as metas automáticas, e
  pré-conferência real sem POST; contratos #134–#142; review aprovado com observações e tratado (M1 fila sem texto
  publicável, M2 texto do modelo não gravado, M3 triagem incoerente). Depois da entrega, decisões 6 a 9 abaixo.
  **2026-09-21: a revisão humana foi feita e a meta fechou** — os 6 textos com acréscimo foram lidos contra a
  publicação de origem e o nível foi aceito (decisão 13), então o critério de avaliação passou de `[~]` para
  atingido **com ressalva escrita**. **Pendente só o gesto manual:** apagar de novo a sonda-lápide
  `ob-li-engage-probe` no painel (conferida em 21/09: ainda lá, v7, respondendo `410`; o MCP não apaga edge)*
- [x] 5.0 Passo na cadência: `ob_li_engage_step`, ramo do `ob_tick` e `ob_campaign_health` *(2026-09-17: migrations
  `026` (+ `_v2_review`), `027` (patch do `ob_tick`, agora o último) e `028` (view) aplicadas e iguais aos arquivos; a
  aplicação da `027` foi negada duas vezes pelo classificador de segurança e só entrou com a sessão fora do modo
  automático. Suítes do arquivo `026` 51/51 com 11/11 mutantes, `027` 25/25, paridade 7/7, `028` 9/9, `024` 53/53, `019`
  50/50, `020` 13/13, `campaign_starved` 14/14 e Node 137/137; contratos #143–#150; chave `false` nas 32 campanhas e 359
  execuções dos crons sem falha. Review aprovado com observações e tratado: M1 (visita `failed` não encerrava o passo)
  e m1 (deadlock com o escritor da edge) corrigidos na `_v2_review`. As **decisões 10 e 11** abaixo, que ficaram
  para antes da 8.0, foram tomadas em 2026-09-21: a 10 virou a condição 18 do detector e a 11 fica como está)*
- [x] 6.0 Leitura das respostas aos comentários *(2026-09-17: migrations `029` (template por mercado, escritor com a
  agenda e as transições de acompanhamento, `ob_li_comment_watch`) e `030` (cron `ob_li_comment_watch` em `37 * * * *`,
  minuto confirmado pela medição do dreno do `pg_net`, que agora sai em segundos); edge `ob-li-engage` com a ação
  `watch`, uma chamada por conta. Detecção real pela conta da Karime e aviso de teste com 204 em `br` e `us`, autorizado
  por ela. Review aprovado com observações e tratado na `ob_li_comment_watch_v2_review` e na edge **v6**: M1 (a última
  checagem só termina com leitura provada, `watch_read`), m1 (aviso sem releitura e aviso abandonado com carimbo), m2
  (lote conta só o que sai, 10 por conta), m3 (tetos de tempo e 429 por conta), m4 (inventário invertido, testes e
  runner de mutantes da `029`), m5 (docs) e m6 (decisão 12 abaixo); m7 foi para a 8.0. Suítes do arquivo `029` 47/47
  com 13/13 mutantes, `019` 50/50, `020` 14/14, `024` 53/53, `027` 25/25; Node 166/166 e 65/65 mutantes. Contratos
  #151–#157. Inerte na prática: ledger vazio e chave desligada. **Pendente:** apagar a lápide `ob-li-engage-probe` (v7)
  no painel)*
- [x] 7.0 Status, relatório e prévia de comentários *(2026-09-17: migrations `031` (`ob_li_engagement_status_v1` e,
  com o review, `_v2_review`) aplicadas, com a prova dentro delas; suítes do arquivo `031` 37/37, `020` 15/15, Node
  182/182 e 79/79 mutantes; contratos #158–#162. Review aprovado com observações e tratado no mesmo dia: M1 (a lista
  irmã ganhou o comentário devolvido à fila depois de reivindicado), M2 (teto de página da prévia), m1 a m8. O cenário da `031` nasce dos corpos REAIS da edge e os passos pulados saem da
  própria `ob_li_engage_step` em modo real. **2026-09-21: a edge foi publicada na v7 pela CLI** (a Karime rodou o
  comando no terminal), porque o `index.ts` a 136.417 bytes não cabe numa chamada de `deploy_edge_function` (#162).
  Publicado = arquivo, byte a byte; a integração HTTP da `preview` foi conferida em produção (401 segredo errado,
  404 campanha inexistente, 409 campanha sem passo — sem chamada externa e sem resíduo). Só o E2E sobre leads reais
  segue na 10.0.)*
- [x] 8.0 Alertas do motor para os passos novos (janela de manutenção 2) *(2026-09-21: migration `032`
  (`ob_engine_alerts_li_engage_18_condicoes`) — detector de 14 para **18 condições**, com `li_engage_error`,
  `li_comment_uncertain`, `li_comment_watch` e `li_engage_sem_progresso`. **Patch âncora-aborta:** lê o corpo vivo,
  confere o md5 e anexa os ramos, então as 14 anteriores ficam byte a byte iguais por construção; a prova reversa
  (recortar 15-18 e devolver o `;`) volta a `b1671827…` a partir do corpo vivo. Corpo novo `b8a9f22c…`, espelho vivo
  agora em `motor/ob_engine_alerts_campanha_parada.sql`. Suítes do arquivo: `032` **45/45** (md5 do texto rodado
  `de420a94…` pelo envelope), `campanha_parada` **14/14**, `012` **60/60**, `016` **10/10**, `014` **45/45** — com a
  ressalva de que `012` e `014` foram enviadas sem comentários (ver README). Janela 15:07:08–15:21:31 UTC autorizada
  pela Karime, rotinas religadas com a MESMA assinatura e as mesmas reações (102 e 87). O cron 38 rodou às 15:15 com as
  18 e devolveu o mesmo conjunto de alertas abertos. Contratos #163–#168. Escopo ampliado com as decisões 10 e 11
  abaixo, resolvidas no dia. **Review aprovado com observações e tratado no mesmo dia, na `033`** (`b8a9f22c…` →
  `684c0890…`, fora de janela: só toca o detector e as 4 condições estavam inertes): C1 (a 18 abria quando a
  matrícula CHEGAVA ao passo — âncora passou a ser o relógio da campanha), M1 (a recusa era invisível, porque a
  trava do dia garante no máximo 1 evento por conta/ação/dia — agora abre na 1ª) e M2 (a taxa diluía comentário
  em visita — agora é por ação). Suíte `033` **50/50**, com 1-14 e 16-17 recortadas do corpo vivo e conferidas
  por md5)*
- [x] 9.0 Plugin 0.5.0: skills, referências e docs, sem publicar *(2026-09-21: branch `feat/passos-engajamento-plugin-0.5.0`,
  **sem merge em `main`** — publicar é a 10.0, decisão 1. Referências da base: `contrato-motor.md` (os três tipos
  passam a implementados **com a chave**, `linkedin_reply_comment` segue não; 6 gotchas novos), `sql-receitas.md`
  (**§3b**, a única ordem que o banco aceita, com as 3 recusas do trigger traduzidas pela frase literal e a prévia
  com `motivo_parada` e 401/404/409) e `como-falar-com-usuario.md` (nomes simples, passo pulado, pausar só o futuro,
  não se apaga, LGPD). `criar-campanha-outbound`: Fase 3b (montagem, com o aviso de permanência **antes** da
  escolha), 3c (ligar antes das pessoas) e **7b (o resumo do RF-42)**; `status-campanha-outbound`: 6 blocos novos
  junto de convite e mensagem + as recusas. Plugin em **0.5.0**; docs corrigidos na raiz, no `engajamento/CLAUDE.md`,
  no `INDEX.md` e no smoke § 2.2. Suítes do arquivo: Node **56/56** (`a3fbccd8…`) e banco **23/23** (`b4e58495…`,
  provado por md5 no envelope), zero resíduo e produção inalterada. Contratos #169–#173. Roteiro escrito em
  `../../034_skill_passos_engajamento.roteiro.md` — executá-lo é a 10.0. **Review tratado no mesmo dia:** C1 (o
  resumo imprimia os tetos de cor, e o teto é da conta — a piloto roda com 5), M1 (a "única ordem que o banco
  aceita" era falsa: o trigger confere três condições no instante do update, e a compensação do idioma virou
  regra na base), M2 (faltava traduzir `barreira_indisponivel`, e a asserção era de mão única), M3 (dois
  caminhos escritos de ativação não citavam o resumo) e mais M4–M7 e os 7 minors)*
- [ ] 10.0 E2E, go-live, piloto e publicação do plugin

## Ordem e dependências

Segue a "Ordem de construção" da spec, com um ajuste: as ações `watch` e `preview` da edge entram nas tarefas que as
usam (6.0 e 7.0), e não na 4.0. Assim cada tarefa entrega e testa uma parte completa.

| Tarefa | Depende de | Observação |
|---|---|---|
| 1.0 | — | **Bloqueia todas.** Se uma premissa falhar, o PRD e a spec são revistos antes de qualquer migration. |
| 2.0 | 1.0 | Fica inerte: nada chama as peças novas. |
| 3.0 | 1.0, 2.0 | Da 2.0, só a suíte de blindagem de catálogo. Precisa de janela de manutenção autorizada. |
| 4.0 | 2.0 | |
| 5.0 | 2.0, 3.0, 4.0 | Inerte enquanto nenhuma campanha tiver a chave ligada. |
| 6.0 | 2.0, 4.0 | |
| 7.0 | 4.0, 6.0 | A prévia usa o preparo da 4.0; o status mostra as respostas da 6.0. |
| 8.0 | 4.0, 5.0 | Precisa de janela de manutenção autorizada. |
| 9.0 | 2.0, 5.0, 7.0 | |
| 10.0 | todas | |

**Janelas de manutenção (3.0 e 8.0).** As suítes 009–015 do v1 recusam rodar com rotina `active` (#60). Em
2026-09-14 estavam ativas `Engagement Networking - Rodrigo - Set/26` e `Engagement Networking - Tiago - Set/26`, as
duas até 2026-10-02 (~00:27 UTC). Pausar e religar exige autorização explícita de Karime Kumagai. Reconferir no dia:
depois de 2026-10-02 pode não haver o que pausar, ou pode haver rotina nova.

## Decisões registradas

1. **(2026-09-14) O plugin 0.5.0 só é publicado depois do resultado da piloto.** A 9.0 escreve as skills numa branch
   sem merge em `main`; o roteiro e a piloto da 10.0 rodam com o plugin local (`claude --plugin-dir`). Publicar é um ato
   de git (#113), e é nesse momento que o time passa a conseguir montar campanha com comentário em qualquer conta.
   - ✅ **Publicado em 2026-10-14, como 0.6.0** (PR **#12**). A 0.6.0 **contém** a 0.5.0: o branch
     `feat/passos-engajamento-plugin-0.5.0` é ancestral do `feat/cold-call-plugin-0.6.0`, então o ato de git que
     faltava publicou as duas frentes de uma vez. O time passa a ver a versão nova com `/plugin marketplace update`.
     A frente **conexões** ficou fora de propósito (em construção, só na árvore de trabalho).
2. **(2026-09-14) A 4.0 inclui uma avaliação dos prompts** com um conjunto rotulado de publicações e textos sintéticos,
   contra os modelos reais. Os testes com mock provam o código; só a avaliação mede a barreira que existe antes do ato
   público.
3. **(2026-09-15) O aviso de resposta a comentário no Discord traz o texto do nosso comentário e o da resposta do
   lead**, no padrão das notificações de resposta que já existem (`discord_template` e `discord_template_email`) e no
   canal do mercado da conta. O texto da resposta continua fora do banco, como a spec decidiu (6.0).
4. **(2026-09-16) A fronteira entre "falhou" e "adia" é a origem do erro** (4.0, 5.0 e 8.0). Nasceu do achado M3 do
   review da 2.0: `failed` é terminal e queima a vaga do comentário, então um erro de limite gravado como `failed`
   perderia o post para sempre.

   | Origem | Exemplos | No ledger | Vaga do comentário | `li_engage_error` |
   |---|---|---|---|---|
   | **Post** | `422 errors/invalid_post`, `404 errors/resource_not_found`, comentários fechados, post fora da data na retentativa | `failed` com `noop`; tenta o próximo post (até 3) | queima, sem custo: ninguém comenta num post que não existe | não conta (no-op, #93) |
   | **Conta indisponível** | conta desconectada (`account_unavailable`) | `requeue`; trava a ação na conta até a virada do dia; o passo adia para a janela seguinte | guardada pela mesma linha | não conta: já existe o alerta de conta caída (#93) |
   | **Conta recusou** | limite (429); 401/403, que também grita (#29) | `requeue`; trava a ação na conta até a virada do dia; o passo adia para a janela seguinte | guardada pela mesma linha | **conta** |
   | **Não se sabe se saiu** | timeout, rede, 5xx depois do envio | `uncertain` → `reconcile` | segue queimada | `li_comment_uncertain` |

   - **Desistência:** 3 dias úteis de problema da conta, contados do primeiro adiamento, e o post vira `failed`
     (`li_engage:conta_indisponivel`); a cadência segue.
   - **Retentativa reconfere a data do post** (60 dias no comentário, ano vigente na curtida). Fora da data, o problema
     passa a ser do post.
   - **O adiamento deixa evento append-only.** `requeue` não grava evento, então o alerta de taxa de falha ficaria cego
     justamente para o limite, que é o caso para o qual ele existe (#87). A 4.0 faz o `requeue` com erro de conta gravar
     um evento próprio, e a 8.0 conta esse evento na taxa, fora o `account_unavailable`.
   - **A trava do dia esgota a cota do dia** em `li_sender_engagement_usage`, que zera sozinha na virada no fuso da conta.
     **Nunca zera `daily_*_cap`**: o teto zerado não expira e é a parada de emergência manual.
5. **(2026-09-16) 422 de `type` desconhecido é tratado como "conta recusou", com três travas** (4.0 e 8.0). O 422 de
   limite nunca foi observado (#125), então o desconhecido mais provável é ele.
   - `requeue` e trava da ação na conta até a virada do dia, como na decisão 4.
   - **Alerta na primeira ocorrência**, sem esperar 5 tentativas e 30%, com status, `type` e o corpo da resposta
     (truncado). É o que faz alguém enxergar o `type` novo e transformá-lo em contrato.
   - **No máximo 2 tentativas no mesmo post.** A segunda vira `failed` (`li_engage:422_desconhecido`) e conta no alerta:
     se o 422 for recusa do texto, e não limite, retentar só repetiria a recusa.
   - A vaga fica ocupada. Retentar é seguro porque a pré-conferência provada roda antes de qualquer novo POST (#126): se
     o comentário tiver saído apesar do 422, ele vira `done` sem segundo envio.
   - Quando o `type` aparecer, ele vira contrato e passa para a classe dele na decisão 4.
6. **(2026-09-16, implementação da 4.0 registrada no review; confirmada pela Karime no mesmo dia) Dois comportamentos
   que a spec não fixava.**
   - **Qualquer 4xx de `type` desconhecido segue a decisão 5, não só o 422** (review m2). Um `400` desconhecido também
     é recusa que se repetiria, e sem o limite de 2 tentativas ele adiaria para sempre. O rótulo da classe continua
     `422_desconhecido` por compatibilidade com o CHECK e o evento; o status real vai em `adiamento.status`, e é esse
     campo que a 8.0 deve mostrar.
   - **Pré-conferência com páginas esgotadas grava `failed` com `noop`, não adia** (review m1). Um post com mais de 500
     comentários nunca teria "não achei" provado, e adiar seria para sempre. Para não chegar lá, o `prepare` descarta
     de graça, antes da IA e da reserva, o post com `comment_counter` acima de 500 (`comentarios_demais`). O `failed`
     fica como rede, e nunca há POST.
7. **(2026-09-16, a Karime delegou: "decida por mim") A curtida da cadência roda também a triagem de comentário, e o
   veredito `duro` barra a curtida** (4.0). Na avaliação, a triagem de curtida do v1 aprovou a maratona e a lasanha
   (fora do B2B), que o RF-32 classifica como tema sensível. O v1 continua intacto e roda primeiro (RF-34 proíbe
   afrouxar, não apertar); a triagem de comentário só aperta. `leve` não barra a curtida (RF-33). Triagem indisponível é
   no-op, como no comentário. O custo é uma chamada de LLM a mais por post curtido, com cache (#30).
8. **(2026-09-16, pedido da Karime depois da revisão da rodada 2) Calibração contra repetição e contra afirmação que o
   post não faz, com a régua de confiança junto** (4.0). Três calibrações (prompts v3, v4 e v5/v5b) e três rodadas de
   avaliação. A última mudança não foi só de prompt: o juiz lista o que a publicação não sustenta antes de decidir, e a
   edge (v4) reprova a lista preenchida como contradição. Repetição e fórmula zeraram; o acréscimo entre os textos que
   publicariam caiu de 16/32 para 6/24, e o que sobrou é leve. **A tolerância para esse resto virou a decisão 13,
   tomada em 2026-09-21: nível aceito, a medir na piloto** (`4_task.md`, "Depois da entrega").
9. **(2026-09-16) Duas confirmações da Karime sobre a 4.0:**
   - **O texto livre que o modelo escreve sobre o post continua sem ser gravado** (review M2): o cache guarda só a
     decisão, e os descartes, só códigos fixos.
   - **A `ob-eng-scan-posts` não é republicada para corrigir o `$&`** ("se for necessário corrigir, faça da forma mais
     segura"). Não é necessário: o placeholder é o fim do prompt do v1, então um `$&`, `$$`, `` $` `` ou `$'` no post só
     duplica ou apaga texto nosso, sem afrouxar a triagem. A correção de uma linha
     (`replace("{{post_text}}", () => text)`) entra na próxima republicação dessa edge por outro motivo.
10. **(2026-09-17; RESOLVIDA pela Karime em 2026-09-21: opção (a)) Preparo de curtida ou comentário que não progride**
    (review M2 da 5.0). Entregue na 8.0 como a condição 18, `li_engage_sem_progresso:<campanha>`, que **não olha
    `next_run_at`** (o tick reagenda a matrícula e a fila nunca vence): a âncora é o último evento real da matrícula
    em `ob_activities`, com piso em `launched_at`, e a porta é `not exists` no ledger. Contrato #167. Quando o `prepare` devolve no-op (conta indisponível na leitura, IA fora do ar, balde de leitura vazio), nada
    é gravado no ledger. A matrícula volta a preparar a cada 2 a 15 min **para sempre**, a desistência de 3 dias úteis
    (decisão 4) não a alcança, e nenhum alerta abre. Exemplo: a chave do OpenRouter fica sem crédito na piloto e a
    campanha para em silêncio. Opções:
    - **(a)** a 8.0 ganha a condição "passo de engajamento sem progresso": matrícula ativa, chave ligada, dentro da
      janela da conta e nenhuma linha do ledger criada ou atualizada para (matrícula, passo) em X horas. Sai das tabelas
      atuais e não mexe na cadência. **Recomendada.**
    - **(b)** o tick grava um evento de início de preparo, e a desistência de 3 dias úteis passa a contar dele quando não
      há linha. Mexe no `ob_li_engage_step` e no inventário dos leitores (#130).
    - **(c)** a edge grava um `requeue` sem linha. Mexe no escritor único; é a mais cara.
11. **(2026-09-17; RESOLVIDA pela Karime em 2026-09-21: opção (a), MANTER) Cota gasta quando a edge devolve a linha sem
    ter agido** (review m3 da 5.0). Nada muda no código: é coerente com "a reserva não volta" (#67) e o ritmo real não
    sofre, porque nada foi publicado. O efeito fica **medido no status da 7.0** durante a piloto, e a decisão é revista
    com dado real se a cota de 8 comentários/dia for consumida sem publicação.
    Cada redisparo reserva cota de novo, mesmo quando a edge devolveu antes de chamar a Unipile (leitura transitória,
    reconferência antes do POST). Com o teto de 8 comentários, uma listagem instável pode gastar a cota do dia sem
    publicar nada. Opções:
    - **(a)** manter: é coerente com "a reserva não volta" (#67), e o ritmo não sofre, porque nada saiu. **Recomendada
      para a piloto**, com o efeito medido no status da 7.0;
    - **(b)** não reservar de novo quando a linha volta sem `adiamento` e já foi reservada no mesmo dia da conta.
12. **(2026-09-17, decisão da Karime no review da 6.0) Opt-out encerra o acompanhamento das respostas** (6.0, review
    m6). Se o lead pede para parar depois que o comentário saiu, o cron não lê mais a thread dele e o aviso de resposta
    que ainda estava pendente não sai: a checagem vira `watch_expired opt_out` e o aviso, `reply_abandoned opt_out`.
    Ler a thread não é contato, mas é tratamento de dado pessoal de quem pediu parada. Contrato #157.

13. **(2026-09-21, decisão da Karime depois de ler os 6 textos) O acréscimo leve que sobrou na rodada 5 é ACEITO, e
    será medido na piloto.** Fecha a pendência da decisão 8. Os 6 textos publicáveis com acréscimo foram lidos um a
    um **contra a publicação de origem**; os outros 18 estavam `ok` na leitura do review e não foram relidos.
    - **Por quê:** o que sobrou é **interpretação de efeito, não fato inventado** ("muda o que a conversa significa",
      "make that cost cut stick", "outperform over the contract lifetime"). A rodada 4 já provou que proibir uma
      fórmula empurra o modelo para outra, e nada publica antes da prévia do RF-42 e da piloto com teto 5/dia. As
      opções descartadas: baixar a temperatura (reduziria variedade e exige rodada 6), calibrar de novo (v6) e juiz
      de modelo mais forte (exigiria a prova de JSON sob `deny` do #24 e encareceria cada comentário).
    - **Padrão a vigiar na piloto:** 2 dos 6 são a **mesma fórmula de permanência** ("stick") sobre o **mesmo post**
      (C07, corte de custo de nuvem). Se reaparecer, é o primeiro padrão a atacar numa v6.
    - **Limite conhecido, decidido junto:** o **validador não confere gramática** e o juiz não foi alterado para
      conferir, então texto com erro de língua publica (o W05 sai com *"em vez no servidor"*). **A rede é a prévia
      do RF-42**, lida por uma pessoa antes de ativar a campanha. Registrado como limite, não como bug aberto.
    - **Onde está a prova:** `../../ob-li-engage.prompt-eval.json`, em `resultados.revisao_humana_rodada_5` e no
      campo `revisao_humana` de cada um dos 6 textos.

14. **(2026-10-14, decisão da Karime) O teto de comentário da conta dela FICA em 5**, e não volta para 8. O 5 deixa de
    ser “teto de piloto” e passa a ser o teto normal daquela conta; as outras 14 seguem em 8.
    - **Por quê:** a piloto fechou **0 de 2** (§5.10 do GO-LIVE). Subir o teto aumentaria o volume de ato público
      **permanente** por dia numa conta cujo retorno ainda não tem evidência nenhuma; o que falta para a meta de ≥ 8%
      significar algo é **volume de leads na rodada**, que não depende deste teto.
    - **O que isto fecha:** o resumo de ativação continua certo ao dizer **5 comentários** (a `034` trava o literal) e
      o “devolver o teto ao valor anterior” do §5 do GO-LIVE não tem mais o que devolver nesta conta.
    - **O que continua aberto:** o **volume da próxima rodada**.

## Pendências abertas, achadas pela piloto (2026-09-25)

Não são decisões: são **trabalho a fazer**, e não têm tarefa dona ainda. Nasceram do contrato **#180**, que a
piloto do RF-45 descobriu ao cair num post que a conta já tinha comentado.

| # | O que está errado | Onde | Tamanho |
|---|---|---|---|
| ~~**P1**~~ | ✅ **FEITO em 2026-09-25** (BUG-01 do QA). `metricas.taxa_de_resposta` exclui `payload.achado_por` **dos dois lados**; na piloto `leads_comentados` foi de 3 para **2**. `aproveitamento_da_triagem` **não** mudou, de propósito: ele mede o funil da IA, que de fato aconteceu | migration `ob_li_status_origem_pre_conferencia`, espelho `../../036_ob_li_status_origem_pre_conferencia.sql` | — |
| ~~**P2**~~ | ✅ **FEITO em 2026-09-25** (BUG-02 do QA). Cada item de `comentarios_publicados` traz **`origem`** (`campanha` \| `ja_estava_no_ar`), e a skill de status ganhou a coluna e a tradução. A metade da edge saiu na **v8** (25/09): `payload.texto_que_sairia` guarda o texto que a campanha tinha escrito, que antes se perdia. Publicado = repositório byte a byte | mesma migration + edge v8 | — |
| **P3** | A suíte **`015`** segue não executável: a guarda de SETUP pede **a conta da Juliana** especificamente. Desde 24/09 existe uma conta `br` ativa (Karime), então ela poderia passar a aceitar **qualquer perfil `br` ativo** | `015_roteiro_dados_reais.test.sql`, guarda de SETUP | trocar a constante por uma busca |
| **P4** | `ob_li_budget` e `ob_li_in_window` estão **vivas no banco sem espelho em nenhum arquivo do repo** — não divergiram, simplesmente não há com o que comparar na conferência do #111 | `v2/implementacoes/` | snapshotar as duas |
| **P5** | A edge de sonda **`ob-li-engage-probe`** (v7, morta, responde `410`) continua publicada | painel do Supabase | gesto manual da Karime — o MCP não apaga edge |

✅ **P1 e P2 foram feitas em 2026-09-25**, antes de a piloto ser medida pela meta de resposta — era a taxa que
elas distorciam. O `../../GO-LIVE-comentarios-linkedin.md` §5.9 registra o que foi corrigido e o que sobrou.

## O QA de 2026-09-25 (`qa_report.md`, `bugs.md`)

Rodado sobre a piloto em produção: **25 dos 28 requisitos passaram**, e nenhum critério de parada do RF-45
disparou. Reprovou por **dois defeitos Alta na medição e na lista de remoção**, mais RF-41 e RF-43 pela metade.
Abriu **12 bugs** (2 Alta, 3 Média, 7 Baixa), dos quais P1 e P2 já estavam nesta fila como pendências.

**Corrigidos no mesmo dia:** BUG-01, BUG-02 (metade de banco), BUG-03, BUG-05 (não precisou de código — o
evento já carregava a origem), BUG-04, BUG-06, BUG-07, BUG-08, BUG-09, BUG-10, BUG-11.
**Aberto:** só o BUG-12 (fragilidade conhecida: `achado_por` não sobrevive à truncagem de 2 KB do payload — hoje inalcançável,
com guarda na suíte Node).

**O review do bugfix (2026-10-01, [`codereview.md`](./codereview.md)): aprovado com ressalvas, tratado no
mesmo dia.** O achado C1 (Alta) era que as três correções discriminavam a linha herdada pela **presença** de
`payload.achado_por`, chave que a edge grava em dois casos opostos — `pre_conferencia` e **`reconcile`**, onde a
campanha publicou. Pela presença, o `reconcile` saía da taxa dos dois lados, era rotulado "a campanha não
publicou nada" e **nascia sem a agenda de 14 dias** (RF-39/RF-40 em silêncio). Corrigido pelo valor, nas
migrations `ob_li_status_herdado_so_pre_conferencia` (`038`) e
`ob_li_record_engagement_herdado_so_pre_conferencia` (escritor **v6**, `039`), contrato **#187**; mais M1 (o
volume conta o herdado de propósito, e a skill passa a dizer a diferença), M2 (a justificativa de
`c_end_motives` estava errada: quem impede o re-despacho é `next_watch_at = null`) e m1–m5. Nenhuma linha viva
mudou de classificação. **Rodadas de 14/10 (do arquivo, pelo SQL Editor):** `024` **54/54** e `029`
**47/47 PASS**; a `031` abortou na asserção **39** (bug do teste, não do produto: ela reusou `v_j` depois de a
asserção 38 trocar a variável, e o `step_id` saiu nulo), foi corrigida no mesmo dia, provada por teste de
fumaça e **rodou 39/39 PASS** com o md5 novo `1e56f85b…`. As de Node seguem verdes (183/183, 62/62, 81/81).
**O tratamento do review está completo**, e o C1 passou a ter prova também em Postgres (asserção 39).

✅ **A piloto FECHOU em 2026-10-09** (`GO-LIVE-comentarios-linkedin.md` §5.10): as duas linhas encerraram
em `agenda_cumprida` às 12:37 UTC, com **7 leituras provadas em cada** e **zero resposta**. Então a meta
principal deu **0 de 2 (0%)** contra ≥ 8% — com n = 2 isso não decide a meta, decide que não há resposta para
mostrar e que a próxima rodada precisa de volume. O que ficou PROVADO é o RF-39 de ponta a ponta em produção.

⚠️ **O que continua sem prova de produção:** o **RF-40** — ninguém respondeu, então nenhum aviso real saiu no
Discord (só o teste autorizado de 17/09 e as suítes). E **"0 contas restringidas" não tem consulta**: é
observação dos 8 perfis no LinkedIn.

## Princípios que valem para todas as tarefas

- **Uma tarefa por vez.** Ao concluir: rodar o agente `task-reviewer` e tratar o review (`../../execute_task.md`),
  marcar a tarefa aqui, registrar o resultado no arquivo dela e parar até a próxima autorização.
- **Tudo pelo Supabase MCP** em `pbvjsixlqnuzcnqahbxu`, com simulação antes de mutar produção. O banco vence a spec:
  reler o corpo vivo antes de alterar `ob_tick`, `ob_engine_alerts` ou `ob_eng_lead_suppression`, e aplicar patch
  derivado do corpo vivo, conferido pelo md5 do corpo normalizado (#84, #111).
- **Nada liga antes da piloto.** A chave `li_engagement_steps` fica desligada em toda campanha até a 10.0, e nenhuma
  campanha no ar muda (RF-19, RF-45).
- **A `unipile-push` e a `ob-eng-scan-posts` não são republicadas.** Servem só de leitura.
- **Ato público** (visita notificada, curtida, comentário) só com autorização explícita no momento. Comentário de teste
  só nos perfis de teste controlado da spec.
- **Função nova nasce fechada** (#117): `search_path` fixo e EXECUTE só para `service_role`. A 2.0 cria a suíte de
  blindagem de catálogo das funções novas, e cada tarefa seguinte a amplia.
- **Suítes de banco:** contas e mercados sintéticos, transação desfeita, guarda de contagem (#48) e sem resíduo. A
  asserção de CHECK confere o **nome** da constraint, não só o SQLSTATE (#109). O placar de fechamento sai de rodar o
  **arquivo salvo** depois da última edição (#90, #110).
- **Fixture alcançável pelo produtor** (#77, #115): o teste de quem lê o ledger usa linhas escritas pelo caminho real,
  com o corpo que a edge ou o tick de fato mandam.
- **Espelho honesto.** Cada migration e cada versão de edge publicada ganha snapshot em `../../` (próximo número livre a
  partir de `021_`; a edge em `../../edge-functions/ob-li-engage/index.ts`). O `../../../INDEX.md` é atualizado, e os
  contratos novos entram no `../../README.md` continuando a numeração (próximo: **#188** — o bugfix de 25/09 usou #184, #185 e #186, e o C1 do review dele, em 01/10, usou #187).
  ⚠️ **Desde a 7.0, republicar a edge não cabe numa chamada da ferramenta** (#162): o `index.ts` tem 136.417 bytes —
  o caminho provado é a CLI do Supabase, que lê do disco. Toda
  tarefa que mexer nela precisa combinar antes por onde vai publicar (painel, CLI, ou outra via que leia do disco).
- **Segredos:** nenhum novo. Unipile e OpenRouter são Edge Secrets; `LI_PUSH_SECRET` fica no Vault e vira o header
  `x-li-secret` ([`CREDENCIAIS.md`](../../../../../CREDENCIAIS.md)).

## Cobertura de requisitos (PRD → tarefa)

| RF | Onde é entregue |
|---|---|
| RF-18 passos combináveis, campanha só de engajamento | 2.0 · 5.0 · 9.0 |
| RF-19 só campanhas novas | 2.0 (trigger da chave) · 5.0 (chave desligada = `linkedin_step_deferred`) · 9.0 · 10.0 |
| RF-20 regras dos demais passos de LinkedIn | 4.0 (reconferência antes do provedor) · 5.0 (prelúdio do tick) |
| RF-21 cotas próprias por conta | 2.0 (tetos e reserva) · 5.0 (teto adia, conta nunca troca) · 7.0 (uso por tipo) |
| RF-22 passo pulado com motivo | 4.0 · 5.0 · 7.0 |
| RF-23, RF-24 visitar perfil | 1.0 (prova) · 4.0 · 5.0 |
| RF-25, RF-26 curtir publicação | 2.0 (vaga) · 4.0 |
| RF-27 comentar sem nunca repetir | 1.0 (pré-conferência) · 2.0 (vaga) · 4.0 (`uncertain`, `reconcile`) · 5.0 |
| RF-28 sugestão de 2 comentários a cada 4 dias | 9.0 |
| RF-29 publicação automática depois das barreiras | 4.0 · 5.0 |
| RF-30, RF-31 triagem; na dúvida, não comenta | 4.0 (com a avaliação dos prompts) |
| RF-32, RF-33 impedimentos e efeitos | 3.0 (opt-out) · 4.0 (famílias na seleção) · 5.0 (opt-out primeiro) |
| RF-34 triagem de curtida do v1 intacta | 4.0 (prompt do v1 sem mudança e equivalência) |
| RF-35 descartes com motivo, agrupados por família | 2.0 · 7.0 · 9.0 |
| RF-36, RF-37 regras do texto e validação | 4.0 (validador, juiz e avaliação) · 10.0 (auditoria na piloto) |
| RF-38 idioma da campanha, tom opcional | 2.0 (trigger) · 4.0 (sem fallback) · 9.0 (skill grava o idioma) |
| RF-39 acompanhar a thread por 14 dias | 6.0 |
| RF-40 aviso no Discord, sem contar como resposta | 6.0 · 7.0 · 9.0 |
| RF-41 lista de remoção manual | 2.0 (ledger) · 7.0 · 9.0 |
| RF-42 resumo de ativação com exemplos reais | 7.0 (dados e prévia) · 9.0 (bloco da skill) · 10.0 |
| RF-43 status junto de convite e mensagem | 7.0 · 9.0 |
| RF-44 conferência das sequências antes de ligar | 5.0 (antes do patch) · 10.0 |
| RF-45 piloto | 10.0 |

## Metas do PRD → onde se medem

| Meta | Medida em |
|---|---|
| ≥ 8% dos leads comentados respondem | 7.0 (fórmula no status) · 10.0 (piloto) |
| 0 contas restringidas; 100% dentro do teto e da janela da conta | 2.0 · 5.0 · 8.0 (alertas) · 10.0 |
| 0 comentários em impedimento duro; 100% aderentes ao RF-36 | 4.0 (avaliação) · 10.0 (auditoria) |
| Aproveitamento da triagem entre 40% e 80% | 7.0 (fórmula) · 10.0 |
| 100% de rastreabilidade | 2.0 (CHECKs do ledger) · 7.0 · 10.0 |
| 0 passos novos em campanha anterior à feature | 2.0 · 5.0 · 10.0 |
