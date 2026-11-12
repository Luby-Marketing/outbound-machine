# Monta o envio dos mutantes da suíte da tarefa 4.0: alertas_04_higiene_email.mutantes.sql com o marcador da suíte
# trocado pelos bytes de alertas_04_higiene_email.test.sql (LF) e o do lote pela lista de mutantes, a partir do `do $mut$`.
# Uso: PYTHONIOENCODING=utf-8 python alertas_04_higiene_email.mutantes.py <saida.sql> <lote 1|2>
#   lote 1 = M0 + regra (K*), região (KR KV ER TR TS CR) e rotina TA..TJ    lote 2 = M0 + TK TL TM, trava (BL CL), vigia (V*),
#   carga (C*), desfazer (X*) e texto (RA). 39 mutantes (review da 4.0). Cada lote cabe nos 120 s do execute_sql.
#   lote 3 = M0 + VB VD VE: a V03 foi reforçada depois que o VD sobreviveu ao lote 2 (vigia avaliado no passado).
#   lote 4 = M0 + CP CQ: a carga com a lista aprovada (tarefa 4.5); 41 mutantes no total.
import sys, hashlib, os
sys.stdout.reconfigure(encoding='utf-8', newline='\n')
B = os.path.dirname(os.path.abspath(__file__))
run = open(os.path.join(B, 'alertas_04_higiene_email.mutantes.sql'), encoding='utf-8', newline='').read().replace('\r', '')
suite = open(os.path.join(B, 'alertas_04_higiene_email.test.sql'), encoding='utf-8', newline='').read().replace('\r', '')
assert '$A04$' not in suite and '$mut$' not in suite and '$q$' not in suite
assert run.count('__SUITE__') == 1 and run.count('__LOTE__') == 1
LOTES = {
    '1': "array['K1', 'K2', 'K3', 'K4', 'KR', 'KV', 'ER', 'TR', 'TS', 'CR', 'TA', 'TB', 'TC', 'TD', 'TE', 'TF', 'TG', 'TH', 'TI', 'TJ']",
    '2': "array['TK', 'TL', 'TM', 'BL', 'VA', 'VB', 'VC', 'VD', 'VE', 'VF', 'CA', 'CB', 'CC', 'CD', 'CL', 'XA', 'XB', 'XR', 'RA']",
    '3': "array['VB', 'VD', 'VE']",  # V03 reforçada depois do lote 2 (o VD ficou vivo): os 3 mutantes que miram a V03
    '4': "array['CP', 'CQ']",  # 4.5: a sobrecarga com a lista aprovada (C10), com a suíte adaptada ao go-live
}
out = run.replace('__SUITE__', suite).replace('__LOTE__', LOTES[sys.argv[2]])
out = out[out.index('do $mut$'):]
assert 'delete' not in out.lower()
open(sys.argv[1], 'w', encoding='utf-8', newline='\n').write(out)
print('suite md5', hashlib.md5(suite.encode('utf-8')).hexdigest(), 'bytes', len(suite.encode('utf-8')))
print('runner md5', hashlib.md5(run.encode('utf-8')).hexdigest())
print('composto bytes', len(out.encode('utf-8')))
