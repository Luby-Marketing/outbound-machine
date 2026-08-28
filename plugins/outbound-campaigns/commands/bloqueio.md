---
description: Manter a lista de empresas que não devem ser prospectadas (bloquear · liberar · consultar).
argument-hint: "[nome ou domínio da empresa, opcional]"
---

Invoque a skill **bloqueio-empresas** (plugin `outbound-campaigns`) para manter a lista de empresas que não
devem ser prospectadas. Fluxo: **consultar primeiro** (a empresa pode já estar lá) → adicionar / remover /
listar → ao bloquear, rodar a varredura de quem daquela empresa já está em campanha e **perguntar** antes de
parar qualquer coisa. Nada é aplicado sem o "sim" do usuário — nem parar, nem reativar, nem inativar cliente.

Empresa / contexto (se houver): $ARGUMENTS
