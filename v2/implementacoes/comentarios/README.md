# Comentários no LinkedIn (`ob_eng_*` v2) — **só spec, não construído**

A **v2** da Rotina de Engajamento: além de reagir, **comentar** as publicações do lead. Continua a
numeração do v1 a partir de **RF-18**, e reaproveita tudo do v1 — mesma rotina, mesma fila, mesma
janela, mesmas supressões, mesma skill `/engajamento`.

**Estado em 2026-09-11: existe o PRD e mais nada.** Sem techspec, sem tarefas, sem migração, sem
código. Esta pasta ganha `.sql`, `edge-functions/` e suítes quando — e se — a construção começar.

| | |
|---|---|
| O que a v2 quer fazer | [`spec/prd.md`](spec/prd.md) |
| O v1, que continua valendo integralmente | [`../engajamento/`](../engajamento/) |
| Como sair do PRD para a construção | [`../../../processo/`](../../../processo/) |

**Os dois riscos que mandam no PRD**, e que qualquer techspec aqui tem que respeitar:

1. **Comentário publicado é permanente.** Esta instância da Unipile não expõe rota de apagar nem de
   editar comentário — a mesma limitação que tirou o desfazer do v1. O que sair, sai para valer, num
   post do lead, assinado por uma pessoa real da Luby.
2. **O LinkedIn pune comentário mais do que curtida**, e a conta que comenta é a mesma que manda
   convite e mensagem do outbound. O teto é próprio e deliberadamente baixo.
