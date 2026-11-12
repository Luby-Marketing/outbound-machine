# Tarefa 7.0: Reprodução, observação de 2 semanas e fechamento

**Status:** no ar — observação de 2 semanas pendente (fechamento feito em 06/11/2026 ~23 h UTC sem mudança em produção;
observação de 09/11 a 20/11 — duas semanas úteis; o fim de semana 07–08/11 é da 5.0; ver [`qa_report.md`](./qa_report.md))

## Visão geral

Provar que o pacote cumpriu os objetivos do PRD com os dados reais e deixar a documentação em pé. A tarefa
reproduz o mês anterior com todas as regras novas, observa o canal por 2 semanas, mede cada objetivo e fecha o
runbook, o INDEX e o contrato do motor. Cobre os Objetivos do PRD e o RF-31 (conferência final dos
agendamentos).

<skills>
### Conformidade com skills

- `outbound-campaigns:motor-outbound-base`: atualizar `references/contrato-motor.md` (supressão por domínio
  morto, alertas de bounce, sem trava automática).
- Agente `.claude/agents/task-reviewer.md`.
</skills>

<requirements>
- **Reprodução de 30 dias:**
  - fonte `email` exata, por `p_agora`;
  - regras de calendário aproximadas, pelas aberturas de `ob_alert_log`;
  - resultado em mensagens por dia útil e por família, contra a meta de no máximo 4.
- **Observação de 2 semanas** depois da última tarefa. Medir por consultas prontas no runbook:
  - mensagens por dia útil;
  - fração de fechamentos com motivo (meta: 100%);
  - alertas abertos há mais de 3 dias que não apareceram no resumo (meta: 0);
  - envios para domínio suprimido (meta: 0);
  - rodadas com sucesso por fonte (meta: ≥ 99%).
- **Conferência dos agendamentos:** 37, 48, 49, 51, 52 e 62 fora; `ob_email_higiene` e `ob_alert_digest` dentro;
  38 intacto.
- **Documentação:**
  - `fase2/ALERTAS-MOTOR-RUNBOOK.md`: tabela de condições nova, as fontes `engine` e `email`, o disparo único, o
    resumo, rollback e consultas de medição;
  - `INDEX.md`: md5 finais, crons, edge v18;
  - `contrato-motor.md`: supressão por domínio, sem trava automática por bounce;
  - `CLAUDE.md` da raiz, se algum gotcha mudar (ex.: "as travas pausam a campanha" deixa de valer).
- Se algum objetivo não for atingido, registrar o número, a causa e a proposta. Não ajustar limites sem decisão da
  Karime.
</requirements>

## Subtarefas

- [x] 7.1 Reprodução de 30 dias com todas as regras e relatório por família. — `motor/alertas_07_reproducao_30d.sql` (fonte `email` exata,
  22 mensagens em 22 dias úteis) + calendário aproximado da 5.0 + log real; total 4,68–5,32 por dia útil (meta ≤ 4 **não atingida**).
- [x] 7.2 Consultas de medição no runbook. — M1–M5 em `motor/alertas_07_medicao.sql` e no runbook (*Medição dos objetivos*).
- [ ] 7.3 Observação de 2 semanas e relatório dos objetivos (atingido / não atingido, com número). — **pendente** (09/11 a 20/11);
  situação de 06/11 por objetivo no `qa_report.md`, seção 3.
- [x] 7.4 Conferência final de crons, funções vivas (md5) e espelhos no repo.
- [x] 7.5 Atualizar runbook, INDEX, contrato do motor e, se preciso, o `CLAUDE.md`.
- [x] 7.6 `qa_report.md` nesta pasta com evidências (consultas, números, capturas do canal sem dados de lead). — sem captura do canal
  (não tenho acesso ao Discord; conferência da Karime pendente).

## Detalhes de implementação

Ver `prd.md` → "Objetivos" e `techspec.md` → "Testes E2E" e "Monitoramento e observabilidade".

## Critérios de sucesso

- Cada objetivo do PRD com número medido e situação (atingido / não atingido com causa).
- Agendamentos e md5 conferidos contra o banco no dia do fechamento.
- Runbook, INDEX e contrato descrevendo o estado final, sem referência a vigia ou trava como ativos.

## Testes da tarefa

- [x] Testes unitários: as consultas de medição devolvem os mesmos números que uma contagem manual sobre um dia
  escolhido. — 06/11, M1–M5 iguais à contagem à mão (`qa_report.md`, seção 4).
- [x] Testes de integração: rodar de novo as suítes 1.0 a 6.0 contra o estado final (as que têm `DELETE` pelo canal
  que lê do disco) e registrar os placares. — nenhuma tem `DELETE`; todas do arquivo pelo envelope (`qa_report.md`, seção 5).
- [ ] Testes E2E: `{test:true}`, um resumo diário real e um fechamento real com motivo, observados no canal. — vistos no banco
  e na edge em 06/11 (resumo 12:05 com 200; ⚪ 13:30 com motivo); **a conferência no canal fica com a Karime**.

## Arquivos relevantes

- todos os `motor/alertas_0*.sql` e `.test.sql`; `motor/edge-functions/ob-engine-alert/index.ts`
- `fase2/ALERTAS-MOTOR-RUNBOOK.md`, `INDEX.md`,
  `plugins/outbound-campaigns/skills/motor-outbound-base/references/contrato-motor.md`, `CLAUDE.md`
- novo: `motor/tasks/prd-alertas-acionaveis/qa_report.md`
