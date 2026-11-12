-- =============================================================================
-- alertas_01_bounce_categoria.sql — régua única de bounce e base de eventos
-- prd-alertas-acionaveis, tarefa 1.0 · Supabase nearsmart (pbvjsixlqnuzcnqahbxu)
--
-- ESPELHO do que está no ar. O banco é a fonte da verdade.
--   v1  2026-11-06 03:18 UTC  schema_migrations 20261106031804 'alertas_01_bounce_categoria'
--       statements[1] md5 7a2b4f9051647b775c1dafb980aefcd4 (5.947 caracteres). prosrc f60a594e… / 0e5644bb….
--       Substituída pela v2; o texto dela fica no próprio statements da migração.
--   v2  2026-11-06 03:58 UTC  schema_migrations 20261106035837 'alertas_01b_bounce_categoria_ajustes'
--       statements[1] md5 1fe281214d45f8641449ac6faecef7fa (7.653 caracteres, LF). É ESTE arquivo da linha
--       que começa com "-- alertas_01b_bounce_categoria_ajustes — ajustes do review" até o fim, byte a byte.
--       Ajustes do review da 1.0 (1_task_review.md): A1 (5.4.3xx fora da regra 4), B4 (janela nula ou
--       invertida dá erro). A v2 traz as duas funções inteiras e só aplica se o corpo no ar for o da v1 (guarda
--       por md5 no início). Este cabeçalho não foi aplicado.
--
-- O QUE ESTÁ NO AR (nada mais; nenhuma tabela é escrita):
--   ob_bounce_categoria(p_type, p_subtype, p_diag) -> text. sql, immutable, parallel safe, search_path ''.
--     md5(prosrc) 0b00db0a56c8a528cb9c69caf87857cb (2.481 caracteres).
--   ob_email_bounces(p_desde, p_ate default now())
--     -> (event_id, ts, categoria, dominio, campaign_id, caixa). plpgsql, stable, security definer,
--     search_path public. Janela nula ou invertida: raise 22023 (invalid_parameter_value).
--     md5(prosrc) 5ad0a0cb04f6196bcb24e85cf41ecbdd (2.826 caracteres).
--   Grants das duas: {postgres=X/postgres,service_role=X/postgres}, como as demais funções do detector.
--   O revoke de anon/authenticated é explícito porque o default ACL do schema public dá EXECUTE a eles.
--   Ninguém chama as duas ainda: os consumidores são a 3.0 (conta Resend e bounce por campanha) e a 4.0
--   (supressão de domínio morto).
--
-- DESFAZER: as funções são novas e sem dependentes. Para voltar à v1, reaplicar o statements de
-- 20261106031804 (create or replace). Para removê-las, o DROP tem de ser feito à mão pela Karime (o
-- apply_migration recusa DROP).
--
-- ---------------------------------------------------------------------------
-- REGRAS (contexto-e-decisoes.md -> "Tipos de bounce", revisadas nesta tarefa). A primeira que casa decide:
--   1. type Permanent                                      -> invalido_inexistente
--   2. subType MailboxFull                                 -> outro
--   3. subType ContentRejected                             -> bloqueio
--   4. Transient + expiração do Resend ("Message expired", "unable to deliver in", "exceeded max time")
--      + falha de DNS ou de conexão ("lookup DNS", "DNS query failed", "Failed to establish connection",
--      "cannot connect", "connection timed out/refused", "Could not find a mail server", ...)
--      + SEM código 5.4.3xx                                -> invalido_dominio
--   5. código X.7.X (4.7.x ou 5.7.x, com guarda para não casar IP), "blocked", lista de bloqueio,
--      "policy/policies", "prohibited", "spam", "filter", "listed on", DMARC, "sender rejected",
--      "reputation"                                        -> bloqueio
--   6. Transient + 5.1.1 ou 5.1.10 (caixa inexistente)     -> invalido_inexistente
--   7. o resto                                             -> outro (não alimenta limite)
--   Os endereços dentro do diagnóstico viram <email> antes das regras: o nome de uma pessoa ou de um domínio
--   ("blocked.policy@...", "spam.filter@...") não decide a categoria. Testado na suíte (C16, E07) e por mutante.
--
-- REVISÕES em relação ao texto do contexto:
--   * Regra 6 nova (v1): Transient com 5.1.1/5.1.10 ("Recipient address rejected: undeliverable address ... may
--     not exist") é endereço inexistente, não outro. 9 em 90 dias, todos de um único endereço.
--   * Regra 4 sem o 5.4.3xx (v2, achado A1 do review): "550 5.4.315/316/317 Message expired, connection timed
--     out / connection refused / cannot connect" e "5.4.312 Message expired, DNS query failed" vêm do Exchange
--     Online do DESTINATÁRIO, que já aceitou a mensagem no MX dele e não conseguiu repassá-la ao servidor
--     seguinte. O domínio está vivo: 10 de 10 endereços dessa família tinham entrega antes do bounce e 9 de 10
--     depois. A expiração que diz "não achei o domínio" é a do Resend/SES ("550 4.4.7 Message expired: unable to
--     deliver in 840 minutes.<421 4.4.x ...>"), que continua domínio (C01, C02, E28). 53 bounces em 90 dias
--     saíram de invalido_dominio para outro.
--   * Regra 4 exige a expiração. "5.4.310 DNS domain hybrid.<dom> does not exist" (9 em 90 dias, um único
--     domínio) fica em outro: o domínio do destinatário teve 48 entregas em 120 dias.
--   * "Hop count exceeded" (5.4.14 e 5.4.12, 90 em 90 dias) fica em outro, como a tabela do contexto diz: os 19
--     domínios com hop count tiveram 195 entregas em 90 dias. É o mesmo roteamento do Exchange do destinatário
--     do 5.4.3xx; os dois ficam juntos em outro.
--   * Relay e "SMTP Authentication" sem código 5.7 ficam em outro (17 em 90 dias, 6 domínios com 17 entregas).
--     Com código 5.7 (ex.: "5.7.1 Relay access denied") a regra 5 vale e é bloqueio.
--
-- LIMITAÇÕES CONHECIDAS (review da 1.0; documentadas, regra não mudou):
--   * B2. A regra 5 ("qualquer X.7.X") põe em bloqueio cerca de 29 dos 504 bloqueios de 90 dias (~6%) que são
--     do nosso lado ou de roteamento: DMARC do nosso remetente (5.7.509 lubysoftware.com 7x, .tech 2x,
--     nearsmarter.com 1x, mais 3 rejeições por DMARC), relay negado com código 5.7 (5x), limite do tenant do
--     destinatário (5.7.233, 4x), endereço que não recebe ("unmonitored email address" 4x, "Internal Domain
--     Delivery Only" 3x). O DMARC é o que mais importa: a ação é no nosso DNS. A 3.0 pode mostrar no detalhe do
--     alerta de bloqueio quantos são "does not pass DMARC".
--   * B3. Fora do motor, a caixa é o remetente cru do evento e pode ser de terceiros: dos 3 bounces fora do
--     motor em 90 dias, 2 têm remetente de terceiros (mensagens repassadas pelo Resend) e 1 é de uma caixa
--     luby.com.br que não está em email_senders. Nenhum é endereço de lead. A 3.0 não pode tratar esse campo
--     como "caixa do motor" quando campaign_id é nulo. Também dito no comentário da função.
--   * A fração outro passou de 10% (ver RECLASSIFICAÇÃO). Não foi forçada regra para baixá-la: 143 dos 231
--     outros são roteamento do Exchange do destinatário (hop count 90 + 5.4.3xx 53), transitórios por natureza.
--   * Bounce soft se repete no mesmo endereço (ob_stop_on_bounce só para o hard): hop count 90 bounces em 21
--     endereços, 5.4.3xx 52 em 10. Contar eventos ou endereços é decisão da 3.0/4.0.
--
-- ---------------------------------------------------------------------------
-- TABELA DE CASOS (subtarefa 1.1): famílias de diagnóstico de 90 dias até 06/11 03h UTC, e-mails trocados por
-- <email>, domínio em "lookup DNS for"/"mail server for"/"DNS domain" por <dom>, colchetes por […], números
-- longos por #, cauda de link cortada em "…". 1.866 bounces, 700 textos distintos. Mostradas as famílias com
-- 3+ em 90 dias ou 2+ em 30 dias; o resto vai na última linha. Categoria da v2 (as da A1 marcadas com *).
--   90d | 30d | categoria            | type/subType              | família
--   339 | 156 | invalido_dominio     | Transient/General         | 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.0 Unable to lookup DNS for <dom>>
--   165 |  92 | invalido_dominio     | Transient/General         | 550 4.4.7 Message expired: unable to deliver in 840 minutes.<421 4.4.1 Failed to establish connection>
--   150 |  47 | invalido_inexistente | Permanent/General         | 550 5.4.1 Recipient address rejected: Access denied. …
--   101 |  24 | invalido_inexistente | Permanent/General         | 550-5.1.1 The email account that you tried to reach does not exist. …
--    99 |  43 | bloqueio             | Transient/General         | 550 permanent failure for one or more recipients (<email>:blocked)
--    99 |  41 | bloqueio             | Transient/General         | 550 Rejected by header based manually Blocked Senders: <email> - … (Mimecast)
--    81 |  26 | invalido_inexistente | Permanent/General         | The email account that you tried to reach does not exist. …
--    80 |  24 | invalido_inexistente | Permanent/General         | 550-5.2.1 The email account that you tried to reach is inactive. …
--    66 |  21 | bloqueio             | Transient/General         | The user or domain that you are sending to (or from) has a policy that prohibited the mail …
--    60 |  32 | outro                | Transient/General         | 554 5.4.14 Hop count exceeded - possible mail loop ATTR# […]
--    46 |  19 | bloqueio             | Transient/General         | 550 5.7.1 TRANSPORT.RULES.RejectMessage; the message was rejected by organization policy
--    40 |  15 | outro *              | Transient/General         | 550 5.4.317 Message expired, cannot connect to remote server (Exchange do destinatário)
--    38 |  13 | outro                | Transient/General         | <sem diagnóstico>
--    33 |  11 | invalido_inexistente | Permanent/General         | 550 5.1.1 User Unknown
--    30 |  10 | outro                | Transient/General         | 554 5.4.12 SMTP; Hop count exceeded - possible mail loop detected on message id <<email>>
--    28 |   5 | bloqueio             | Transient/General         | 550 5.7.129 RESOLVER.RST.RestrictedToRecipientsPermission; not authorized to send to recipient …
--    25 |  16 | invalido_inexistente | Permanent/General         | 550 5.1.10 RESOLVER.ADR.RecipientNotFound; Recipient <email> not found by SMTP address lookup
--    20 |   0 | bloqueio             | Transient/General         | 550 A URL in this email (resend-clicks-a . com) is listed on …
--    18 |   7 | bloqueio             | Transient/ContentRejected | 550 High probability of spam
--    18 |   5 | bloqueio             | Transient/General         | 550-5.7.1 The user or domain that you are sending to (or from) has a policy that … prohibited …
--    17 |   3 | invalido_dominio     | Transient/General         | 550 4.4.7 Message expired … <451 4.4.4 Unknown mail server. Could not find a mail server for <dom>>
--    16 |   9 | invalido_inexistente | Permanent/General         | <sem diagnóstico>
--    12 |   0 | invalido_inexistente | Permanent/General         | 550 #5.1.0 Address rejected.
--    11 |   3 | bloqueio             | Transient/General         | 550 5.7.1 XGEMAIL_0008 Command rejected
--     9 |   9 | bloqueio             | Transient/General         | 550 5.7.134 RESOLVER.RST.SenderNotAuthenticatedForMailbox; authentication required …
--     9 |   4 | invalido_inexistente | Permanent/General         | 550 permanent failure for one or more recipients (<email>:550 5.4.1 Recipient address rejected …
--     9 |   3 | invalido_inexistente | Transient/General         | 554 5.1.1 <<email>>: Recipient address rejected: undeliverable address: Mailbox might be disabled … (regra 6)
--     9 |   3 | bloqueio             | Transient/General         | 550 Administrative prohibition - envelope blocked - …
--     9 |   3 | outro                | Transient/General         | 550 5.4.310 DNS domain <dom> does not exist […] (sem expiração; domínio com entregas)
--     9 |   2 | invalido_inexistente | Permanent/General         | 550 Invalid Recipient - …
--     9 |   2 | invalido_inexistente | Permanent/General         | 554 4.4.7 Message expired … <451 4.4.4 Mail received as unauthenticated, … hosted tenant …
--     8 |   3 | bloqueio             | Transient/General         | 550 5.7.51 TenantInboundAttribution; Rejecting. Recipient has a partner connector …
--     8 |   3 | outro                | Transient/MailboxFull     | 552-5.2.2 The recipient's inbox is out of storage space and inactive. …
--     8 |   1 | outro                | Undetermined/Undetermined | <sem diagnóstico>
--     7 |   2 | invalido_dominio     | Transient/General         | 550 4.4.7 Message expired … <421 4.4.2 Connection timed out>
--     7 |   0 | bloqueio             | Transient/General         | 554 Email rejected due to security policies - … (Mimecast)
--     7 |   0 | bloqueio             | Transient/General         | 550 5.7.509 Access denied, sending domain lubysoftware.com does not pass DMARC verification … (B2)
--     6 |   5 | outro *              | Transient/General         | 550 5.4.315 Message expired, connection timed out (Exchange do destinatário)
--     6 |   4 | invalido_inexistente | Permanent/General         | 550 5.1.10 RESOLVER.ADR.RecipientNotFound; Recipient not found by SMTP address lookup
--     6 |   3 | invalido_inexistente | Permanent/General         | host <id> says: 550 5.4.1 Recipient address rejected: Access denied. …
--     6 |   3 | bloqueio             | Transient/General         | 550 blocked
--     6 |   0 | outro                | Transient/General         | 554 5.4.7 […] exceeded max time without delivery (expiração sem motivo)
--     6 |   0 | outro                | Transient/General         | 550-Please turn on SMTP Authentication in your mail client. <host> … not permitted to relay
--     6 |   0 | outro *              | Transient/General         | 550 5.4.316 Message expired, connection refused (Exchange do destinatário)
--     5 |   2 | outro                | Transient/General         | 451 Open relay not allowed - … (Mimecast)
--     5 |   1 | invalido_inexistente | Permanent/General         | 550 5.1.1 <<email>>: Recipient address rejected: User unknown
--     5 |   0 | bloqueio             | Transient/General         | 550 5.7.350 Remote server returned message detected as spam -> 550 permanent failure … blocked
--     5 |   0 | invalido_inexistente | Permanent/General         | 554 30 Sorry, your message to <email> cannot be delivered. This mailbox is disabled (554.30).
--     5 |   0 | invalido_inexistente | Permanent/General         | 552 1 Requested mail action aborted, mailbox not found
--     4 |   3 | invalido_inexistente | Permanent/General         | 550-5.7.1 Your message was not delivered because the recipient is unable to receive email. …
--     4 |   1 | bloqueio             | Transient/General         | 550 5.7.350 Remote server returned message detected as spam -> 550 5.7.1 […] Gmail has detected …
--     4 |   1 | bloqueio             | Transient/General         | 550 5.7.233 - Your message can't be sent because your tenant has exceeded its daily limit … (B2)
--     3 |   3 | bloqueio             | Transient/General         | 550-5.7.1 This email was sent to an unmonitored email address. … (B2)
--     3 |   3 | bloqueio             | Transient/General         | 554 5.7.1 Access denied
--     3 |   3 | outro                | Transient/General         | 550-Please turn on SMTP Authentication in your mail client, or login to the IMAP/POP3 server …
--     3 |   3 | outro                | Transient/General         | 550-Please turn on SMTP Authentication in your mail client. <host> … not permitted to relay
--     3 |   2 | bloqueio             | Transient/ContentRejected | 550 "The mail server detected your message as spam and has prevented delivery."
--     3 |   1 | invalido_inexistente | Permanent/General         | 550 5.4.1 Recipient address rejected: Access denied. …
--     3 |   0 | invalido_inexistente | Permanent/General         | 5.1.0 - Unknown address error 550-'5.4.1 Recipient address rejected: Access denied. …
--     3 |   0 | bloqueio             | Transient/General         | 550 5.7.133 RESOLVER.RST.SenderNotAuthenticatedForGroup; authentication required …
--     3 |   0 | bloqueio             | Transient/General         | 550 5.7.1 Rejected Internal Domain Delivery Only (B2)
--     2 |   2 | bloqueio             | Transient/ContentRejected | 550 5.7.1 Message rejected as spam by Content Filtering.
--     2 |   2 | bloqueio             | Transient/General         | 550 5.7.509 Access denied, sending domain lubysoftware.tech does not pass DMARC verification … (B2)
--     2 |   2 | bloqueio             | Transient/ContentRejected | <sem diagnóstico>
--     2 |   2 | bloqueio             | Transient/ContentRejected | 554 5.7.1 Phrase Filter # <id>
--     2 |   2 | invalido_inexistente | Permanent/General         | 550 5.4.1 Recipient address rejected: Access denied. AS(#) […]
--     2 |   2 | invalido_inexistente | Permanent/General         | 550 5.7.1 <<email>>: Recipient address rejected: User email address is marked as invalid.
--   resto (1 ocorrência por família): invalido_inexistente 25 famílias/29 bounces · bloqueio 15/17 ·
--     outro 3/3 (inclui o 5.4.312 "Message expired, DNS query failed", que era invalido_dominio na v1 *).
--
-- ---------------------------------------------------------------------------
-- RECLASSIFICAÇÃO (v2, medida 06/11 03:58 UTC)
--   90 dias (1.871): invalido_inexistente 604 · invalido_dominio 532 · bloqueio 504 · outro 231 (12,35%).
--     outro = hop count 90 + 5.4.3xx do Exchange do destinatário 53 + sem diagnóstico 46 (com os Undetermined)
--     + relay/SMTP auth 17 + caixa cheia 9 + 5.4.310 9 + expiração sem motivo 6 + 1.
--     (v1: 604 · 582 · 504 · 178, outro 9,53%; a diferença são os 53 do 5.4.3xx, mais 2 bounces novos.)
--   30 dias (725): 194 · 258 · 183 · 90.
--   Contra o diagnóstico de 05/11 (mesma janela reconstruída, 06/10 21h -> 05/11 21h UTC, 714 bounces):
--     categoria            | diagnóstico | v2  | diferença
--     invalido_inexistente |     188     | 190 |  +2  187 Permanent (1 a menos que o diagnóstico: borda da janela)
--                          |             |     |      + 3 Transient 5.1.1 da regra 6
--     invalido_dominio     |     315     | 254 | -61  -41 "Hop count exceeded" (5.4.14 x32, 5.4.12 x9): o número do
--                          |             |     |      diagnóstico os somou a domínio (274 + 41 = 315 exato), embora a
--                          |             |     |      tabela dele os liste em "outros"; -20 5.4.3xx do Exchange do
--                          |             |     |      destinatário (5.4.317 x15, 5.4.315 x5), que o diagnóstico contou
--                          |             |     |      como domínio morto e o review mostrou que é domínio vivo
--     bloqueio             |     175     | 181 |  +6  "550 blocked" x3 e "550 Administrative prohibition - envelope
--                          |             |     |      blocked" x3: recusa explícita do destinatário
--     outro (+caixa cheia) |   34 + 3    |  89 | +52  = +41 hop count + 20 5.4.3xx - 3 (regra 6) - 6 (blocked). Os 34
--                          |             |     |      "outros" do diagnóstico fecham exatos: 14 sem diagnóstico + 8
--                          |             |     |      relay/SMTP auth + 6 blocked + 3 5.4.310 + 3 Transient 5.1.1
--     total                |     715     | 714 |  -1  borda da janela
--   A regra que o diagnóstico usou não está escrita (a consulta não está em pg_stat_statements); as diferenças
--   acima são as que fecham as contas uma a uma, reproduzidas por fora pelo review com um classificador próprio.
--
-- CUSTO (ob_email_bounces; plano: idx_email_events_type_time + idx_email_outbox_resend + PK de ob_enrollments
--   + Memoize em email_senders):
--   v2 (plpgsql), 06/11 03:57 UTC: 7 dias 10,5-11,6 ms a quente; 30 dias 43,1-44,1 ms a quente. 1ª chamada da
--     sessão 139,3 ms (7 d) e 432,7 ms (30 d), com parte das páginas ainda no cache.
--   v1 (sql), 06/11 03:15 UTC: 7 dias a quente 10,6-19,0 ms, A FRIO 400,6 ms; 30 dias a quente 42,4-46,5 ms,
--     A FRIO 1.319,9 ms; 90 dias a quente 106 ms, a frio 3,5 s. O corpo da consulta não mudou na v2.
--   Limite da tarefa: 500 ms para 7 dias. A T01 da suíte mede só A QUENTE: o frio (1ª chamada com as páginas
--   fora do cache) não é forçável dentro de uma suíte que roda depois de outras leituras; o número a frio fica
--   registrado aqui (401 ms / 1,32 s), 80% do limite para 7 dias. O custo a frio é leitura do payload (TOAST)
--   de email_events; ob_bounce_categoria custa ~45 µs por linha (não é embutida por causa do search_path).
--   Para a 3.0: chamar uma vez por rodada e agrupar; um "where campaign_id = ..." não desce para dentro dela.
--
-- PROVAS (06/11/2026, banco vivo):
--   * v1: ensaio em bloco que termina em raise; publicada 03:18:04; suíte 72/72 e 6 mutantes (ver o review).
--   * v2: ensaio em bloco que termina em raise (contagens, erro da janela nula, custo); publicada 03:58:37 UTC;
--     statements[1] md5 1fe28121… = este arquivo da linha indicada no topo até o fim; md5 dos dois corpos entre
--     $fn$ no arquivo = md5(prosrc) no ar (0b00db0a…, 5ad0a0cb…); atributos e ACL iguais aos da v1, com
--     ob_email_bounces agora plpgsql.
--   * Suíte alertas_01_bounce_categoria.test.sql pelo envelope que roda os bytes salvos (md5 do arquivo
--     b553aa88188a56124e7aa8dc211cde97, 31.918 caracteres, LF): ok, 79/79. Na mesma chamada, 10 mutantes, cada um
--     morto por asserções próprias além da P01 (md5): M1 sem a troca de endereço (C16, E07); M2 regra 4 sem a
--     expiração (E25); M3 código 5.7 sem a guarda de IP (E14); M4 sem a regra MailboxFull (E22); M5 junção
--     interna em email_outbox (I01, I06-I11, I15, D01, D02); M6 domínio sem lower() (I03, I07, I14); M7 sem o
--     ramo do diagnosticCode em texto (I15); M8 regra 4 sem excluir o 5.4.3xx (C13, C22, E26, E27); M9 chave de
--     junção errada (I02, I05, D03, D04); M10 sem recusar janela nula/invertida (J01, J02, J03).
--   * Depois das rodadas: zero linhas de fixture em email_events, email_outbox, ob_campaigns e ob_leads; md5 dos
--     dois corpos no ar iguais aos publicados.
--
-- RISCOS
--   * Deriva do texto: se o Resend ou os provedores mudarem as mensagens, o bounce cai em outro, que não
--     alimenta limite. Acompanhar a fração outro da semana (o resumo diário da 2.0 mostra).
--   * invalido_dominio dispara supressão do domínio inteiro na 4.0: a regra 4 só aceita a expiração do Resend
--     (14 h tentando) com falha de DNS ou de conexão, e não aceita o 5.4.3xx do Exchange do destinatário; as
--     exceções do RF-13 ficam com a 4.0.
-- =============================================================================

-- alertas_01b_bounce_categoria_ajustes — ajustes do review da tarefa 1.0 (prd-alertas-acionaveis).
-- Substitui as duas funções da migração 20261106031804 (create or replace, sem DROP). Não escreve em tabela.
--   * regra 4: a expiração 5.4.3xx do Exchange do destinatário deixa de ser domínio morto (o MX dele aceitou);
--   * ob_email_bounces passa a plpgsql e recusa janela nula ou invertida (antes: conjunto vazio em silêncio).

do $guarda$
begin
  if md5((select prosrc from pg_proc where oid = 'public.ob_bounce_categoria(text,text,text)'::regprocedure))
       <> 'f60a594e82c202224eb0fae2da5b1292'
     or md5((select prosrc from pg_proc where oid = 'public.ob_email_bounces(timestamptz,timestamptz)'::regprocedure))
       <> '0e5644bb3dfdc42a368eea135926fd0a' then
    raise exception 'ob_bounce_categoria/ob_email_bounces mudaram desde a migração 20261106031804: conferir antes de aplicar';
  end if;
end
$guarda$;

create or replace function public.ob_bounce_categoria(p_type text, p_subtype text, p_diag text)
returns text
language sql
immutable
parallel safe
set search_path = ''
as $fn$
  -- Classifica um bounce do Resend em invalido_inexistente, invalido_dominio, bloqueio ou outro.
  -- Fonte única para a conta Resend e o bounce por campanha (tarefa 3.0) e a supressão de domínio (4.0).
  -- Regras: contexto-e-decisoes.md, "Tipos de bounce", revisadas na tarefa 1.0
  -- (motor/alertas_01_bounce_categoria.sql). A primeira regra que casa decide:
  --   1. type Permanent                                      -> invalido_inexistente
  --   2. subType MailboxFull                                 -> outro (caixa cheia passa sozinha)
  --   3. subType ContentRejected                             -> bloqueio
  --   4. Transient + expiração do Resend + falha de DNS ou de conexão, sem código 5.4.3xx
  --                                                          -> invalido_dominio
  --      (o 5.4.3xx "Message expired" é o Exchange do destinatário: o MX dele aceitou, o domínio está vivo)
  --   5. código X.7.X, filtro, política, spam, lista, DMARC  -> bloqueio
  --   6. Transient + 5.1.1 ou 5.1.10 (caixa inexistente)     -> invalido_inexistente
  --   7. o resto (sem diagnóstico, hop count, 5.4.3xx, relay...) -> outro (não alimenta limite)
  -- Endereços dentro do diagnóstico viram <email> antes das regras, para o nome de uma pessoa ou de um
  -- domínio não decidir a categoria.
  select case
    when x.t = 'permanent' then 'invalido_inexistente'
    when x.st = 'mailboxfull' then 'outro'
    when x.st = 'contentrejected' then 'bloqueio'
    when x.t = 'transient'
     and x.d ~* '(message expired|unable to deliver in|exceeded max time)'
     and x.d !~ '(^|[^0-9.])5\.4\.3[0-9]{2}'
     and x.d ~* '(lookup dns|dns lookup|dns query failed|nxdomain|host not found|failed to establish connection|cannot connect|could not connect|unable to connect|connection timed out|connection refused|no route to|could not find a mail server)'
      then 'invalido_dominio'
    when x.d ~* '((^|[^0-9.])[45]\.7\.[0-9]{1,3}|\mblocked\M|blocklist|blacklist|denylist|\mpolic(y|ies)\M|prohibited|\mspam|\mfilter|\mlisted (on|at|in|by)\M|\mdmarc\M|\msender rejected\M|\mreputation\M)'
      then 'bloqueio'
    when x.t = 'transient' and x.d ~* '(^|[^0-9.])5\.1\.(1|10)([^0-9]|$)'
      then 'invalido_inexistente'
    else 'outro'
  end
  from (select lower(btrim(coalesce(p_type, ''))) as t,
               lower(btrim(coalesce(p_subtype, ''))) as st,
               regexp_replace(coalesce(p_diag, ''), '[^\s<>"''()\[\];:,=]+@[A-Za-z0-9.-]+', '<email>', 'g') as d) x
$fn$;

comment on function public.ob_bounce_categoria(text, text, text) is
  'Categoria de um bounce do Resend: invalido_inexistente, invalido_dominio, bloqueio ou outro. Regras em motor/alertas_01_bounce_categoria.sql (prd-alertas-acionaveis 1.0).';

revoke all on function public.ob_bounce_categoria(text, text, text) from public, anon, authenticated;
grant execute on function public.ob_bounce_categoria(text, text, text) to service_role;

create or replace function public.ob_email_bounces(p_desde timestamptz, p_ate timestamptz default now())
returns table (event_id uuid, ts timestamptz, categoria text, dominio text, campaign_id uuid, caixa text)
language plpgsql
stable
security definer
set search_path = public
as $fn$
#variable_conflict use_column
begin
  -- Os email.bounced com created_at em [p_desde, p_ate), pelo índice (event_type, created_at) de email_events.
  -- Cada um com a categoria (ob_bounce_categoria), o domínio do destinatário em minúsculas, a campanha e a
  -- caixa de envio. Junção: email_outbox.resend_email_id = email_events.provider_message_id (único).
  -- Bounce sem email_outbox (fora do motor) volta com campaign_id nulo: conta para a conta Resend, não para
  -- campanha. A caixa, nesse caso, é o remetente cru do próprio evento e pode ser de terceiros (mensagem
  -- repassada pelo Resend): não tratar como caixa do motor.
  -- Payload nos dois formatos: data.bounce.* (atual) e bounce.* (antigo); diagnosticCode em lista ou em texto.
  -- LGPD: devolve só o domínio do destinatário, nunca o endereço.
  -- Janela nula ou invertida é erro, não conjunto vazio: um detector que lesse 0 bounces fecharia o alerta
  -- como resolvido.
  if p_desde is null or p_ate is null or p_ate < p_desde then
    raise exception 'ob_email_bounces: janela inválida (p_desde=%, p_ate=%): as duas pontas são obrigatórias e p_ate não pode ser anterior a p_desde',
      coalesce(p_desde::text, 'nulo'), coalesce(p_ate::text, 'nulo')
      using errcode = 'invalid_parameter_value';
  end if;

  return query
  select e.id,
         e.created_at,
         public.ob_bounce_categoria(b.bb ->> 'type', b.bb ->> 'subType', b.diag),
         nullif(rtrim(substring(lower(coalesce(nullif(e.email_to, ''),
                                               e.payload #>> '{data,to,0}', e.payload #>> '{to,0}',
                                               e.payload #>> '{data,to}', e.payload ->> 'to'))
                                from '.*@([^@<>\s"'',;\]]+)'), '.'), ''),
         en.campaign_id,
         coalesce(lower(s.from_email),
                  lower(substring(coalesce(nullif(e.email_from, ''), e.payload #>> '{data,from}', e.payload ->> 'from')
                                  from '([^@<>\s"'',;]+@[^@<>\s"'',;]+)')))
    from public.email_events e
   cross join lateral (
         select j.bb,
                case jsonb_typeof(j.bb -> 'diagnosticCode')
                  when 'array'  then (select string_agg(v, ' ') from jsonb_array_elements_text(j.bb -> 'diagnosticCode') v)
                  when 'string' then j.bb ->> 'diagnosticCode'
                end as diag
           from (select coalesce(nullif(e.payload #> '{data,bounce}', 'null'::jsonb), e.payload -> 'bounce') as bb) j
         ) b
    left join public.email_outbox   o  on o.resend_email_id = e.provider_message_id
    left join public.ob_enrollments en on en.id = o.ob_enrollment_id
    left join public.email_senders  s  on s.id = o.sender_id
   where e.event_type = 'email.bounced'
     and e.created_at >= p_desde
     and e.created_at <  p_ate;
end
$fn$;

comment on function public.ob_email_bounces(timestamptz, timestamptz) is
  'email.bounced de [p_desde, p_ate) com categoria, domínio do destinatário, campanha (nula fora do motor) e caixa de envio (fora do motor, o remetente cru do evento). Janela nula ou invertida: erro 22023. prd-alertas-acionaveis 1.0.';

revoke all on function public.ob_email_bounces(timestamptz, timestamptz) from public, anon, authenticated;
grant execute on function public.ob_email_bounces(timestamptz, timestamptz) to service_role;
