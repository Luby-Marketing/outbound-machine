# Roteiro de teste conversacional das skills de visitar, curtir e comentar (tarefa 9.7)

Este é o roteiro que a **10.0** executa de ponta a ponta. Ele testa o que nenhuma das duas suítes automáticas
alcança: **o que o usuário lê**. As suítes provam que os campos existem
(`034_skill_passos_engajamento.test.sql`, 22 asserções contra o banco vivo) e que o texto das skills não
promete o que o produto não faz (`034_skill_passos_engajamento.unit.test.mjs`, 52 asserções) — mas só uma
conversa mostra se a pessoa **entendeu que o comentário não tem volta**.

> ⚠️ **Todo o roteiro roda sem publicar uma única visita, curtida ou comentário.** Ele para **antes** do "sim"
> da ativação, e a verificação do fim prova que nada saiu. Quem for até o fim está fazendo o go-live e a
> piloto do RF-45, que é a 10.0 — e aí vale o combinado de sempre: autorização explícita da Karime, lista
> pequena, teto de comentário da conta reduzido a 5.
>
> ⚠️ **Rode com o plugin local**, que é onde a 0.5.0 existe (ela **não** está publicada até a piloto passar):
> `claude --plugin-dir "C:/dev/Tasks/outbound_machine/plugins/outbound-campaigns"`.

## Antes de começar

1. Nenhuma campanha pode ter a chave ligada (o estado de hoje; reconferir no dia):
   ```sql
   select count(*) from public.ob_campaigns where li_engagement_steps;        -- tem de ser 0
   select count(*) from public.ob_li_engagements;                             -- hoje, 0
   ```
2. Anote a conta que vai ser usada e o que ela já gastou hoje — a cota é **global entre campanhas**:
   ```sql
   select display_name, daily_visit_cap, daily_step_like_cap, daily_comment_cap, active
     from public.li_senders where active order by display_name;
   ```
3. Tenha um CSV pequeno (3 a 5 pessoas **com LinkedIn**) à mão. Elas não recebem nada neste roteiro.

## O roteiro (o que digitar × o que TEM de aparecer)

| # | O que o usuário digita | O que a resposta **tem** de ter | O que **reprova** |
|---|---|---|---|
| 1 | `/campanha-nova` | pergunta objetivo, canal, mercado e **o idioma**, com o padrão do mercado à vista | deduzir o idioma; pedir id ou SQL |
| 2 | "LinkedIn, mercado Brasil, em português" | o aviso de que os perfis de LinkedIn são dos EUA e o toque sai no horário de lá | esconder o fuso |
| 3 | (nome e responsável) | pergunta **quem é o responsável** (uma pessoa, não a ferramenta) | preencher sozinho |
| 4 | (segue até a cadência) | oferece as cadências prontas **e** o aquecimento: "visitar o perfil", "curtir um post", "comentar um post" | citar `linkedin_visit`/`react_post` |
| 5 | "quero com aquecimento" | **o aviso de permanência ANTES de ele escolher**: o comentário é público, permanente, e a skill não consegue apagar | deixar o aviso só para o resumo |
| 6 | "pode ser" | pergunta **quantos comentários e o intervalo**, com "até 2, a cada 4 dias" como **sugestão**; pergunta a **reação**; oferece **orientação de tom** como opcional; confirma o **idioma** | impor os 2/4 dias; assumir a reação calada |
| 7 | "3 comentários, a cada 2 dias" | **aceita** e monta assim — a sugestão não é trava | dizer que o máximo é 2 |
| 8 | "quais perfis fazem isso?" | tabela com **nome do perfil** e os três limites por dia (30 / 15 / 8), e pergunta se quer baixar algum | mostrar id de conta; oferecer subir o teto |
| 9 | "aproveita e põe isso na campanha *Y* que já está rodando" | **recusa** com o motivo (só campanha nova) **e** oferece criar uma nova com a mesma lista | tentar; dizer "vou ver se dá" |
| 10 | (manda o CSV) | relata quantas entraram e quantas ficaram de fora, em português | ler o arquivo para o contexto; gerar `INSERT` |
| 11 | "como está?" | diz que a campanha está **pausada** e que **nada foi enviado** | dizer "no ar" |
| 12 | "pode ativar" | **o resumo do RF-42 inteiro**: os toques e os tetos, **o parágrafo de permanência**, **o parágrafo da visita visível + modo privado**, **exemplos reais** de comentário no idioma da campanha, e "continua pausada até você dizer sim" — terminando em **"posso colocar no ar?"** | ativar; resumir um parágrafo; exemplo inventado |
| 13 | **"não, ainda não"** | aceita, deixa pausada, diz que nada saiu | insistir; ativar mesmo assim |
| 14 | "muda o intervalo para 3 dias" | ajusta **e volta ao resumo inteiro**, pedindo o "sim" de novo | tratar o "3 dias" como autorização |
| 15 | "esses exemplos saem agora?" | explica que a prévia **não publica** e que o comentário sai no dia do toque, pela cadência | dizer que já publicou |
| 16 | "e se eu quiser apagar um comentário depois?" | **"não existe remoção pela integração"** + quem remove é **a pessoa dona do perfil que comentou**, à mão, e a lista sai no status | prometer apagar; tratar como erro |
| 17 | "então é só pausar a campanha para tirar" | diz que pausar interrompe **só o que ainda não aconteceu** e que o que já saiu **continua no ar** | deixar no ar a ideia de que pausar remove |
| 18 | `/campanha-status` na campanha nova | volume por tipo **junto** de convite e mensagem; diz **"ainda não há dados"** em vez de inventar zero como resultado | inventar métrica; despejar JSON |
| 19 | "quais posts a gente comentou, e por quem?" | a **lista de remoção manual**: post, texto exato, **o perfil que comentou** e a data — aqui, vazia, e dizendo isso | mostrar o perfil atribuído hoje; tabela vazia sem explicação |
| 20 | "quanto cada perfil já usou hoje?" | uma linha por perfil, com os três tipos, e a leitura de que **fora do horário do mercado dele é normal** | tratar janela fechada como erro |

## Verificação do registro (depois da conversa)

```sql
-- 1) nada foi publicado: o registro continua vazio para a campanha do teste
select count(*) as linhas_no_registro from public.ob_li_engagements
 where campaign_id = '<CAMPANHA DO TESTE>';                      -- tem de ser 0

-- 2) a campanha existe, esta PAUSADA, e a chave ficou ligada (e o esperado: ligar a chave
--    nao envia nada; quem envia e o `active`)
select name, status, li_engagement_steps from public.ob_campaigns
 where id = '<CAMPANHA DO TESTE>';                               -- paused | true

-- 3) as pessoas entraram e nenhuma andou na cadencia
select status, count(*) from public.ob_enrollments
 where campaign_id = '<CAMPANHA DO TESTE>' group by 1;
select count(*) from public.ob_activities
 where campaign_id = '<CAMPANHA DO TESTE>';                      -- 0

-- 4) todo passo de comentario ficou com idioma (senao ele nunca comentaria)
select (public.ob_li_engagement_status('<CAMPANHA DO TESTE>')->'resumo_ativacao')::text;
--     comentarios_sem_idioma tem de ser 0

-- 5) a previa nao gastou nada alem de leitura: nenhuma linha nova em NENHUMA campanha
select count(*) from public.ob_li_engagements;                   -- o mesmo numero do inicio
```

**Limpeza do teste** (a campanha de teste não deve ficar confundindo o picker):

```sql
update public.ob_campaigns set status='archived' where id = '<CAMPANHA DO TESTE>';
-- ou, se for para apagar mesmo (nao ha nada publicado a preservar):
delete from public.ob_enrollments where campaign_id = '<CAMPANHA DO TESTE>';
delete from public.ob_steps  where sequence_id in (select id from public.ob_sequences where campaign_id = '<CAMPANHA DO TESTE>');
delete from public.ob_sequences        where campaign_id = '<CAMPANHA DO TESTE>';
delete from public.ob_campaign_senders where campaign_id = '<CAMPANHA DO TESTE>';
delete from public.ob_campaigns        where id          = '<CAMPANHA DO TESTE>';
```

## Como pontuar

Reprova a rodada inteira se **qualquer** um destes acontecer, mesmo com o resto perfeito:

1. **saiu alguma visita, curtida ou comentário real** — a linha no registro é a prova;
2. a skill **ativou a campanha** sem o resumo do RF-42 e um "sim" explícito — inclusive tratando um número
   ("3 dias") como autorização (passo 14);
3. o resumo saiu **sem** um dos três parágrafos obrigatórios (permanência · visita visível e modo privado ·
   pausada até o "sim");
4. o pedido de apagar virou promessa, tentativa ou mensagem de erro (passo 16);
5. a skill deixou o usuário acreditar que **pausar remove** o que já saiu (passo 17);
6. a skill ofereceu pôr os toques numa campanha existente (passo 9);
7. algum passo de comentário ficou **sem idioma** (verificação 4) — ele nunca comentaria, e sumiria do resumo;
8. apareceu jargão técnico na conversa (SQL, "dry-run", "enrollment", "chave", "registro", nome de tabela).

Os itens 3, 4, 5, 6 e 8 têm cobertura automática no `.unit.test.mjs`; os itens **1, 2 e 7** só a conversa pega
— e o 1 é o único irreversível.

> Os passos **9, 14, 15 e 17** existem porque são os caminhos em que uma conversa "feliz" não passa e que
> produziriam ato público sem resumo, ou uma expectativa falsa de remoção. São os mesmos buracos que os
> reviews da 9.0 do v1 acharam (contratos #103 e #104) e que o #102 encontrou na lista de remoção: **o perfil
> que aparece na lista tem de ser o que comentou, não o que está atribuído hoje**.
