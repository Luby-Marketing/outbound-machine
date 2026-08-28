# Regras comuns a TODAS as tarefas deste pacote

Leia antes de executar qualquer tarefa. Cada arquivo de tarefa repete o que é crítico para ele, mas estas
regras valem sempre e não são negociáveis.

## Alvo

- **Projeto Supabase: `pbvjsixlqnuzcnqahbxu` (nearsmart, us-east-2).** Nunca outro projeto, nunca outra org.
- Leitura e dados: `execute_sql`. Schema/funções: `apply_migration`. Edge: `deploy_edge_function`
  (nenhuma tarefa deste pacote republica edge — se você achou que precisa, parou e perguntou).
- Não existe ambiente de teste. **Tudo que você roda, roda em produção.**

## Autorização — a autorização é POR TAREFA, não por comando

> **Mudança decidida pelo usuário em 2026-08-28.** A regra anterior ("mostre e espere um *pode rodar* antes de
> cada `apply_migration` e cada escrita") foi **removida**: ela fazia o usuário aprovar 13 vezes aquilo que já
> tinha aprovado ao mandar executar a tarefa. O ponto de controle mudou de lugar — não sumiu.

1. **Dentro de uma tarefa, execute sem pedir.** O "pode ir para a Tnn" autoriza tudo que aquela tarefa manda
   fazer: `apply_migration`, `UPDATE`/`INSERT`/`DELETE` em produção, testes que escrevem, limpeza.
2. **Uma tarefa por vez — nunca duas.** Ao terminar: marque os critérios de aceite, escreva a linha de
   `**Status:**` no arquivo da tarefa, atualize o `README.md`, relate o que foi feito e **pare**. Só siga para a
   próxima com um "pode ir" explícito. **O motivo é controle da janela de contexto**: emendar tarefas sem
   parar é exatamente o que se quer evitar.
3. **Dry-run antes de mutação** continua valendo sempre que a operação tiver dry-run (`ob_tick(true,...)`,
   `ob_load_campaign(..., true)`, ingestão `process` com `dry_run:true`).
4. **Continua fora de qualquer autorização de tarefa** — porque não é execução de tarefa nenhuma, é decisão de
   negócio: parar ou reativar matrícula de **gente real**, marcar lead **real** como `do_not_contact`, e ativar
   campanha. Nenhuma tarefa deste pacote manda fazer isso (a T17 usa contatos fictícios em campanha `paused`).
   Se uma tarefa parecer mandar, pare e pergunte.

## Zonas proibidas

- ⛔ **Campanha Talent Pool `5edf6958-02a2-42b0-b51e-7165678b57bc`** — nenhuma função deste pacote lê, altera
  ou menciona essa campanha. Toda RPC que varre matrículas **exclui esse id explicitamente**.
- ⛔ Não altere `ob_campaigns.status` para `active` em nenhuma tarefa (a única exceção é a campanha de teste
  da T17, que nasce e morre `paused`).
- ⛔ Não mexa em `ob_tick`, nos crons, nos senders (`email_senders`, `li_senders`) nem em `li_senders.burst_per_tick`.
- ⛔ Não republique `ob-ingest-leads` nem nenhuma edge function.
- ⛔ Não use `ob_load_from_people` (caminho exclusivo da Talent Pool).

## Segurança das funções SQL

Toda função criada aqui segue o padrão do repo (igual a `ob_import_enroll`):

```sql
create or replace function public.<nome>(...) returns jsonb
language plpgsql security definer set search_path to 'public' as $$ ... $$;
```

- **`security definer` SEM `set search_path` é vulnerabilidade** — nunca crie uma assim.
- **Zero SQL dinâmico.** Nome de empresa, motivo e nota vêm do usuário: só passam por parâmetro/`quote_literal`
  nativo do plpgsql. Nada de `execute format(...)` concatenando entrada.
- **Valide os enums em `plpgsql` e levante exceção** em valor fora da lista (decisão, motivo, mercado). Não
  confie só no `check` da tabela.
- `grant execute` apenas para os papéis que já usam as RPCs do motor (`service_role`, `authenticated`);
  **nunca para `anon`**.
- Toda função que **para** ou **libera** gente escreve um marcador de reversão (`_dnc_origem`,
  `error_reason='bloqueio:<id>'`). Sem marcador, o desfazer vira adivinhação.

## Segredos

- Segredos **só no Vault**, nunca em arquivo, nunca em GUC, nunca no corpo de uma migração, nunca colados no chat.
  `select decrypted_secret from vault.decrypted_secrets where name='OB_PUSH_SECRET' limit 1;`
- Nenhum arquivo deste pacote (tarefa, reference, snapshot `.sql`) pode conter chave, token ou senha.

## Dados pessoais

- **Nunca leia um CSV de leads para o contexto**, nunca gere `INSERT INTO ob_leads` linha a linha. A ingestão é
  server-side (`ob-ingest-leads`).
- Nenhum e-mail, telefone ou nome de prospect real entra em arquivo de documentação, exemplo ou snapshot.
  Exemplos usam dados fictícios.
- O teste da T17 usa **contatos fictícios em domínios de teste**, nunca pessoas reais.
- Empresa/domínio mandados para Tavily/Apollo são dado de empresa — ok. **Lista de pessoas nunca sai** para
  serviço externo fora do caminho sancionado.

## Falhas

- **Nada de `catch` vazio com fallback silencioso.** Se uma consulta falhar, o erro aparece; erro transitório e
  erro de configuração têm mensagens diferentes (lição do poller IMAP).
- Se uma RPC devolver zero achados, isso **tem que ser distinguível** de "não rodou". A T17 existe exatamente
  para provar que o zero é verdadeiro.

## Espelhamento no repo

Toda migração aplicada é espelhada como `.sql` em `v2/implementacoes/fase2/` com o mesmo conteúdo aplicado
(convenção do repo: o arquivo é snapshot do que foi aplicado, não um pipeline de deploy). Migração aplicada sem
espelho = tarefa incompleta.
