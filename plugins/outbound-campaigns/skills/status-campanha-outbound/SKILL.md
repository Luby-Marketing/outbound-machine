---
name: status-campanha-outbound
description: >-
  Mostra o ANDAMENTO / report de status de uma campanha da Outbound Machine (motor ob_*, Supabase nearsmart
  pbvjsixlqnuzcnqahbxu). USE quando o usuário quiser ver como uma campanha está indo — "status da campanha X",
  "como está a campanha", "relatório da campanha", "quantos aceitaram / responderam / abriram", "andamento do
  outbound", "me dá um report". Mostra também os toques de aquecimento no LinkedIn — visitar o perfil, curtir e
  comentar — junto de convite e mensagem: volume por tipo, comentários publicados com o texto (a lista de
  remoção manual), pulados e descartes por família, respostas aos comentários e limite por perfil ("quais posts
  a gente comentou", "quem respondeu o comentário", "quero apagar um comentário").
  SÓ LEITURA (não altera nada). Para criar use criar-campanha-outbound; para
  adicionar leads use adicionar-leads-campanha. Só motor ob_* do nearsmart.
---

# Status / report de campanha (`ob_*`)

## Antes de começar (obrigatório)
1. **Carregue a skill-base `motor-outbound-base`** (Skill tool) — contrato do motor e a regra de linguagem.
2. **O usuário é NÃO-técnico.** O report sai em **métricas de marketing + uma leitura de 1–2 linhas**, nunca com
   "enrollment/outbox/connection_sent_at" ou nomes de tabela. Só leitura — não altera nada. Projeto:
   `pbvjsixlqnuzcnqahbxu`, via `execute_sql` (bastidor).

> **Verdade de envio do LinkedIn:** **convite** = `li_outbox.connection_sent_at`; **mensagem** =
> `li_outbox_steps.sent_at` (ação `message`/`inmail`) — `connection_sent_at` só existe para convite, e campanha
> só de mensagens (as de conexões de 1º grau) teria **zero** por ele. Nunca o `dispatched` do tick (que conta
> lookup). Isto é bastidor — no report, diga "convites enviados" e "mensagens enviadas".

---

## Fluxo

### 1. Escolher a campanha (por nome)
⛔ **Use a receita e o bloco de `sql-receitas.md §0b` (picker)** — o mesmo que a skill de adicionar leads usa.
⚠️ **Não liste a partir de `ob_campaign_overview`**: aquela view só enxerga campanhas registradas, e campanha
criada fora do plugin fica invisível — **a Talent Pool, que está NO AR, não aparece nela**. Perguntar
"como está a Talent Pool?" e ouvir que ela não existe é o pior erro possível nesta skill.
Se ele não disser qual, mostre a lista ou reporte as que estão no ar.

### 2. Coletar as métricas (bastidor)
Descubra os canais da campanha (pelos toques) e colete só o que se aplica. Consultas `execute_sql`:

```sql
-- pessoas por situação
SELECT status, count(*) FROM public.ob_enrollments WHERE campaign_id='<CAMP>' GROUP BY status ORDER BY 2 DESC;

-- LinkedIn: a verdade de envio (convite por connection_sent_at; MENSAGEM por li_outbox_steps.sent_at)
SELECT count(o.connection_sent_at) convites, count(o.connection_accepted_at) aceites,
       count(DISTINCT o.id) FILTER (WHERE EXISTS (SELECT 1 FROM public.li_outbox_steps s WHERE s.outbox_id = o.id
                                                   AND s.action IN ('message','inmail') AND s.sent_at IS NOT NULL)) pessoas_com_mensagem,
       count(o.replied_at) respostas
FROM public.li_outbox o
WHERE o.ob_enrollment_id IN (SELECT id FROM public.ob_enrollments WHERE campaign_id='<CAMP>');

SELECT count(*) mensagens_enviadas
FROM public.li_outbox_steps s JOIN public.li_outbox o ON o.id = s.outbox_id
WHERE s.action IN ('message','inmail') AND s.sent_at IS NOT NULL
  AND o.ob_enrollment_id IN (SELECT id FROM public.ob_enrollments WHERE campaign_id='<CAMP>');

-- E-mail: por situação do envio
SELECT status, count(*) FROM public.email_outbox
WHERE ob_enrollment_id IN (SELECT id FROM public.ob_enrollments WHERE campaign_id='<CAMP>')
GROUP BY status ORDER BY 2 DESC;

-- erros / expirados
SELECT status, error_reason, count(*) FROM public.ob_enrollments
WHERE campaign_id='<CAMP>' AND status IN ('error','expired') GROUP BY 1,2 ORDER BY 3 DESC;

-- o motor está enviando? (o tick roda)
SELECT jobname, active FROM cron.job WHERE command LIKE '%ob_tick%';
```
> `opened` de e-mail é inflado por scanners — trate como sinal fraco; priorize entregue/clique/resposta/bounce.

**Se a campanha tiver toques de visitar / curtir / comentar** (os tipos `linkedin_visit`, `linkedin_react_post`
ou `linkedin_comment_post` na sequência), colete também o status deles — uma chamada só,
`sql-receitas.md §3b (c)`. Ela é só leitura e devolve tudo o que os blocos da seção 4 precisam.

### 3. Apresentar o report (em português de marketing)
Monte um relatório legível com **taxas**, não só contagens, e uma interpretação curta. Exemplo de tom:

> **Campanha "Squads US" — no ar desde 20/07**
> LinkedIn: 120 convites enviados · 14 aceitaram (12%) · 9 mensagens enviadas · 3 responderam.
> E-mail: 300 enviados · 288 entregues · 9 cliques · 2 respostas · 1 bounce (0,3%).
> Pessoas: 400 na campanha (260 aguardando, 120 em andamento, 20 concluídas).
> **Leitura:** saudável. O ritmo está limitado pelo limite semanal dos perfis de LinkedIn — por isso ainda tem
> gente na fila. Bounce baixo, sem alertas.

- **Alertas** (diga só se houver, em português): bounce alto (>2–3%), muitos erros/expirados, o motor parado
  (tick desligado), ou tudo parado **fora do horário comercial** (isso é normal — explique, não alarme).
- Se uma métrica vier vazia, diga que **ainda não há dados** (campanha recém-criada / sem envio) — não invente.

### 4. Visitar, curtir e comentar (só se a campanha tiver esses toques)

Os toques de aquecimento aparecem **junto de convite e mensagem**, no mesmo relatório, nunca num anexo à parte.
Regras de apresentação, válidas para os seis blocos: **toda tabela tem cabeçalho com nome**, os números e os
estados são **rotulados por escrito** e **nada depende de cor** (o "🟢/🔴" pode existir, mas sempre ao lado da
palavra). Zero é zero; ausência de dado é *"ainda não há dados"*.

**`ENGAJAMENTO-VOLUME`** — o que saiu, por tipo de toque (de `volume`):

> | Toque | Feitos | Pessoas alcançadas | Na fila | Pulados | Descartados | Falhas |
> |---|---|---|---|---|---|---|
> | Visitar o perfil | {visita.concluidos} | {visita.leads_alcancados} | {visita.na_fila} | {visita.passos_pulados} | {visita.descartados} | {visita.falhas} |
> | Curtir um post | {curtida.concluidos} | … | … | … | … | … |
> | Comentar um post | {comentario.concluidos} | … | … | … | … | … |

⛔ **"Feitos" é o toque que terminou, e em comentário isso não é o mesmo que "a campanha publicou".** Conte na
lista `comentarios_publicados` quantos itens têm `origem = ja_estava_no_ar`; se houver algum, escreva a
diferença **na mesma linha**, assim: *"Comentar um post: 3 toques concluídos, dos quais **1 já estava no ar** —
nesse a campanha não publicou nada, só encontrou um comentário que o perfil já tinha feito naquele post. Então
**2** comentários foram publicados por esta campanha."* Sem essa frase, a pessoa lê "3" aqui e "2" na taxa de
resposta, na mesma tela, e não tem como saber qual está certo (os dois estão: medem coisas diferentes).

**`COMENTARIOS-PUBLICADOS`** — a lista completa, **que é também a lista de remoção manual** (de
`comentarios_publicados`; sem limite, um item por comentário). Apresente sempre com esse nome e com o **perfil
que comentou** — só ele consegue remover:

> | Pessoa | Empresa | Post | Comentário publicado | Origem | Quem comentou | Quando | Respondeu? |
> |---|---|---|---|---|---|---|---|
> | {lead_nome} | {empresa} | {post_url} | "{texto}" | {origem} | {conta_nome} | {comentado_em} | {lead_respondeu_em} |
>
> Para remover qualquer um: é **à mão**, pela pessoa da coluna "Quem comentou", entrando no post. Não existe
> remoção por aqui.

⛔ **Traduza `origem`, nunca imprima o código.** `campanha` = *"escrito e publicado por esta campanha"*;
`ja_estava_no_ar` = *"a pessoa da coluna já tinha comentado esse post antes — a campanha só encontrou, e
**não publicou nada**"*. A coluna existe porque **os dois entram na lista de remoção** (para apagar à mão os
dois contam), mas são coisas diferentes: no item `ja_estava_no_ar`, o texto mostrado é **o que está de fato
no post**, não o que a campanha teria escrito — e ele pode até estar **em outro idioma** que o da campanha.
Se alguém perguntar "a campanha comentou com essa pessoa?", a resposta para esse item é **não**.

- `sumiu_em` preenchido = o comentário **não está mais no post** (alguém removeu, ou o post saiu do ar). Diga
  isso na linha e **mantenha o item na lista**.
- Se a campanha ainda não comentou ninguém, diga *"nenhum comentário publicado até agora"* — não imprima a
  tabela vazia.

**`PODE-TER-SAIDO`** — de `pode_ter_sido_publicado`. São comentários em que **não se sabe** se saíram. Nunca
trate como erro nem como publicado:

> | Pessoa | Post | Situação | Desde | O que fazer |
> |---|---|---|---|---|
> | {lead_nome} | {post_url} | {situacao} | {desde} | conferir no post antes de tentar de novo |

Traduza `situacao`: `incerto` = "não sei se saiu; o sistema está conferindo sozinho" · `em_voo` = "saiu para
publicação e ainda não voltou resposta" · `devolvida_pela_conta` = "o perfil recusou na hora (limite do dia,
normalmente) e a tentativa voltou para a fila".

**`PULADOS-E-DESCARTES`** — os toques que não aconteceram, e sem cara de erro. São **duas listas diferentes**,
e cada uma tem a sua tabela: **descartes** (`descartes_por_familia`) é *"olhei este post e não serve"*;
**passos pulados** (`pulados_por_motivo`) é *"não cheguei a ter post nenhum para olhar"*. Não some as duas.

**Descartes, agrupados por família** (de `descartes_por_familia`):

> | Família | Quantos | O que significa |
> |---|---|---|
> | Pediu para não receber | {total} | a pessoa pediu para parar — nenhum toque sai para ela |
> | Assunto sensível | {total} | luto, demissão, política, polêmica ou fora do mundo B2B: não comentamos |
> | Post não avaliável | {total} | só imagem/vídeo, texto curto demais ou idioma não identificado |
> | Contexto do post | {total} | vaga de emprego, repost sem texto próprio, comentários desabilitados, post com mais de 60 dias |
> | Texto reprovado | {total} | a IA escreveu, mas o texto não passou na conferência — nada foi publicado |

**Passos pulados, por motivo** (de `pulados_por_motivo`, que traz `{acao, motivo, total}` — uma linha por
combinação):

> | Toque | Por quê | Quantos |
> |---|---|---|
> | {acao} | {motivo traduzido} | {total} |
>
> **Isto não é erro:** quando não há post que dê para comentar, o toque é pulado e a campanha segue para o
> próximo. Convite e mensagem daquela pessoa continuam normalmente.

⛔ **Traduza `motivo`, sempre — nunca imprima o código.** Os quatro que existem:

| `motivo` | Como dizer |
|---|---|
| `li_engage:sem_post_elegivel` | "não achei nenhum post que desse para comentar" |
| `li_engage:perfil_nao_encontrado` | "não consegui abrir o perfil dessa pessoa" |
| `li_engage:opt_out` | "a pessoa pediu para não receber" |
| `li_engage:sem_idioma` | "esse toque ficou sem idioma definido e por isso nunca comenta" — **avise**, é configuração, não acaso: a campanha precisa ser refeita com o idioma no passo |

E `acao` vem como `visita`, `curtida` ou `comentario` — use os nomes de sempre ("visitar o perfil", "curtir um
post", "comentar um post").

As cinco famílias vêm em `familia` como `opt_out`, `tema_sensivel`, `nao_avaliavel`, `contexto_post` e
`validacao` — traduza sempre; nunca imprima o nome técnico. `falhas_por_motivo` com `sem_efeito` alto significa
post que sumiu ou não aceita comentário: diga "o post saiu do ar", não "falhou".

**`RESPOSTAS-AOS-COMENTARIOS`** — de `respostas`:

> | Medida | Valor |
> |---|---|
> | Pessoas que responderam ao nosso comentário | {leads} |
> | Respostas no total | {total} |
> | Ainda em acompanhamento | {em_acompanhamento} |
>
> Cada resposta **avisa no canal do time** quando acontece. ⛔ **Resposta a comentário não é resposta da
> campanha:** a sequência daquela pessoa **continua** (convite e mensagem seguem), e ninguém responde o
> comentário pela ferramenta.

Se `avisos_pendentes` > 0 há mais de uma hora, diga que **o aviso ainda não saiu** (e que já existe alerta
automático para isso). O **texto da resposta não fica guardado** — se o usuário pedir, explique que é preciso
abrir o post.

**`COTAS-POR-PERFIL`** — quanto cada perfil já usou hoje, por tipo (de `cotas`). O limite é **por perfil, por
dia e vale para todas as campanhas juntas**:

> | Perfil | Visitas hoje | Curtidas hoje | Comentários hoje | Janela | Situação |
> |---|---|---|---|---|---|
> | {conta_nome} | {visita.usado}/{visita.teto} | {curtida.usado}/{curtida.teto} | {comentario.usado}/{comentario.teto} | Aberta agora | Conectado |

⛔ **As duas últimas colunas são texto, nunca `true`/`false`.** `janela_aberta_agora` vira **"Aberta agora"**
ou **"Fora do horário ({fuso})"**; `ativa` vira **"Conectado"** ou **"Desconectado"**. Escrever `false` numa
célula quebra a regra de estados rotulados lá de cima — e "false" não diz à pessoa o que está acontecendo.

- Janela fechada fora do horário do mercado daquele perfil **é normal** — diga "fora do horário comercial dele
  ({fuso}), volta a rodar amanhã", não "parado".
- **"Desconectado"** é perfil fora do ar: aí sim avise, porque nada sai por ele.
- Cota no teto ("8/8") não é erro: *"o limite do dia foi atingido; o resto continua amanhã"*.

**Métricas** (de `metricas`), com a conta à vista, não só a porcentagem:
> "**{pct}%** das pessoas comentadas responderam ({leads_com_resposta} de {leads_comentados})."
> "A IA analisou {posts_analisados} posts e aprovou {aprovados_na_triagem} ({pct}%)."

Quando `pct` vier vazio, diga *"ainda não dá para calcular"* — **não escreva 0%**.

### 5. Recusas honestas (a saída vem na mesma frase)

- **"Apaga esse comentário."** / **"Desfaz."**
  > "A remoção automática não existe: o LinkedIn não abre esse caminho para a gente, nem para apagar nem para
  > editar. Quem consegue é a pessoa dona do perfil que comentou, à mão, entrando no post. Segue a lista com o
  > link, o texto e quem comentou."

  Entregue o bloco `COMENTARIOS-PUBLICADOS` na sequência. ⛔ Nunca diga "removi", "desfiz", "cancelei",
  "revertido" — e não trate o pedido como erro.
- **"Pausa a campanha para tirar os comentários."**
  > "Posso pausar, e aí nada novo sai. Mas o que já foi curtido e comentado **continua no ar** — pausar não
  > apaga nada."
- **"Acrescenta o comentar nessa campanha que já está rodando."**
  > "Nessa não dá: o motor só aceita esses toques em campanha nova, montada antes de as pessoas entrarem. Quer
  > que eu crie uma campanha nova com eles e leve essa mesma lista?"

  Ofereça `/campanha-nova`. Esta skill **só lê** — não cria, não edita e não ativa nada.
- **"Antes de apagar essa pessoa da base…"** — lembre da remoção manual primeiro: depois que o cadastro sai,
  a lista some e o comentário continua público.
