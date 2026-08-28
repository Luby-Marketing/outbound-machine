# T15 — Aviso no gerador offline `csv_to_ob_leads.py`

**Bloco:** B (plugin) · **Depende de:** T09 · **Bloqueia:** nada
**Arquivo:** `plugins/outbound-campaigns/scripts/csv_to_ob_leads.py`

**Status:** ✅ **concluída em 2026-08-28** · aviso em 3 lugares (--help · relatório · topo do .sql) · 5/5 critérios verificados rodando o script

## Objetivo

O gerador offline é o atalho de emergência para lotes pequenos: valida um CSV e **imprime SQL para revisão**,
sem tocar no banco. Ele **não confere a lista de bloqueio** — e quem usar precisa saber disso na hora, não
depois. O aviso vira parte da saída do script.

## Passos

1. Acrescentar ao **relatório de validação impresso** (e ao topo do `.sql` gerado, como comentário) uma linha
   destacada, em pt-BR:
   ```
   ⚠️  ATENÇÃO: este gerador NÃO confere a lista de bloqueio (block_company).
       O caminho normal (endpoint ob-ingest-leads) cruza a lista automaticamente.
       Se você usar este SQL, confira o lote manualmente antes de matricular.
   ```
2. Acrescentar a mesma frase ao `--help`/docstring do script.
3. **Não** implementar checagem de bloqueio no script: ele é offline por definição, não acessa o banco, e um
   check pela metade seria pior que nenhum (daria falsa segurança).

## Critérios de aceite

- [x] `python plugins/outbound-campaigns/scripts/csv_to_ob_leads.py --help` mostra o aviso.
- [x] Rodar o script num CSV de exemplo imprime o aviso no relatório.
- [x] O `.sql` gerado começa com o aviso em comentário.
- [x] O script **continua sem nenhuma conexão de banco** (nenhum import de driver, nenhuma credencial).
- [x] Comportamento de validação/geração inalterado: mesmo CSV → mesmo SQL de antes (fora o comentário no topo).

## Requisitos de segurança

- ⛔ **Não dê acesso a banco a este script.** Ele existe justamente por ser offline; adicionar credencial aqui
  criaria mais um lugar onde segredo pode vazar para um arquivo.
- ⛔ O aviso não pode ser suprimível por flag — é a única proteção neste caminho.
- Nenhum dado real de lead nos exemplos do `--help`.

## Rollback

`git checkout -- plugins/outbound-campaigns/scripts/csv_to_ob_leads.py`
