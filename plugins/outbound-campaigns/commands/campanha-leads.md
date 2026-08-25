---
description: Adicionar novos leads (CSV) a uma campanha ob_* já existente, com dry-run e checagem de estado.
argument-hint: "[nome/id da campanha opcional]"
---

Invoque a skill **adicionar-leads-campanha** (plugin `outbound-campaigns`) para inserir um lote novo de leads
numa campanha existente. Siga o fluxo: escolher a campanha → detectar canais (cobertura do CSV) → **avisar se a
campanha está `active`** (os leads começam a receber já) → validar/inserir o CSV → dry-run → load → atualizar o
registro.

Campanha alvo / contexto (se houver): $ARGUMENTS
