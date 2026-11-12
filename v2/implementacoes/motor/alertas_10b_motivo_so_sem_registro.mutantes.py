"""Runner de mutantes da correção 10b (alertas_10b_motivo_so_sem_registro): M0, M25 (a 10b sem efeito) e as guardas G4/G5.
Roda a 10b (sem a conferência) + a suíte da 10.0 numa subtransação por mutante; termina em raise exception 'MUTANTES …'.
Só roda ANTES de publicar a 10b (a guarda espera o motivo 8b143e3e). Uso: python -I alertas_10b_motivo_so_sem_registro.mutantes.py (escreve mut10b.sql no diretório atual).
"""
import hashlib, sys
sys.stdout.reconfigure(encoding='utf-8', newline='\n')
M='C:/dev/Tasks/outbound_machine/v2/implementacoes/motor/'
def lf(p): return open(M+p,'rb').read().replace(b'\r\n',b'\n').decode('utf-8')
mig=lf('alertas_10b_motivo_so_sem_registro.sql'); sui=lf('alertas_10_resend_webhook_parado.test.sql')
CORTE='do $confere$'
b1=mig.split('$b1$',1)[1].split('$b1$',1)[0]; c1=mig.split('$c1$',1)[1].split('$c1$',1)[0]
MUT=[('M0','comp','',''),
     ('M25','comp','$c1$'+c1+'$c1$','$c1$'+b1+'$c1$'),
     ('G4','guarda',"('public.ob_alert_motivo(text, text, timestamptz)', '8b143e3e55a61f0024f447ab941702ae')","('public.ob_alert_motivo(text, text, timestamptz)', '8b143e3e55a61f0024f447ab941702af')"),
     ('G5','guarda',"$b1$         and o.provider_message_id in (select v.resend_email_id from enviados v);","$b1$         and o.provider_message_id in (select v.resend_email_id from enviados  v);")]
desc={'M0':'sem mutação','M25':'10b sem efeito (o lado B do motivo como na 10.0)','G4':'estado de partida do motivo diferente','G5':'âncora da 10b que não existe'}
lin=[]
for mid,t,de,para in MUT:
    alvo=mig.split(CORTE)[0] if t=='comp' else mig
    if de: assert alvo.count(de)==1,(mid,alvo.count(de))
    lin.append("    ('%s','%s',$q10$%s$q10$,$q10$%s$q10$,'%s')"%(mid,t,de,para,desc[mid]))
for tag in ('$M10$','$S10$','$q10$'): assert tag not in mig and tag not in sui
s=f"""do $mut$
declare
  v_mig  text := $M10${mig}$M10$;
  v_sui  text := $S10${sui}$S10$;
  v_corte constant text := $q10${CORTE}$q10$;
  m record; v_err text; v_cai text; v_lin text; v_out text := '';
begin
  raise warning '[ARQUIVO 10.0 mutantes-10b mig md5=% · suite md5=%]', md5(v_mig), md5(v_sui);
  for m in select * from (values
{(','+chr(10)).join(lin)}
  ) v(id, tipo, de, para, descr) loop
    begin
      execute replace(case m.tipo when 'comp' then split_part(v_mig, v_corte, 1) else v_mig end,
                      case when m.de = '' then chr(1) else m.de end, m.para);
      execute v_sui;
      v_err := 'sem placar';
    exception when others then v_err := sqlerrm;
    end;
    select string_agg(x[1], ',' order by x[1]) into v_cai from regexp_matches(v_err, E'\\n(\\\\d\\\\d) ', 'g') x;
    v_lin := m.id || ' (' || m.descr || '): ' || case when v_err like 'PLACAR%' then split_part(v_err, ' · ', 1) || ' · caíram ' || coalesce(v_cai, 'nenhuma') else 'ABORTOU: ' || left(v_err, 160) end;
    raise warning 'MUTANTE alertas_10b mig md5=% · %', md5(v_mig), v_lin;
    v_out := v_out || E'\\n' || v_lin;
  end loop;
  raise exception 'MUTANTES alertas_10b · mig md5=% · suite md5=% %', md5(v_mig), md5(v_sui), v_out;
end
$mut$;"""
open('mut10b.sql','w',encoding='utf-8',newline='\n').write(s)
print(len(s.encode()), 'delete' in s.lower(), hashlib.md5(mig.encode()).hexdigest(), hashlib.md5(sui.encode()).hexdigest())
