-- =====================================================================
-- PRUEBAS FASE 104 · Costes VII: almacén con inventario permanente (migración 0120 · v0.81.0 · ADR 0092)
-- ---------------------------------------------------------------------
-- Diseño v0.81.0 (16-12-2026). Con el caso «Salsas Laurisilva, S. L. (ficticia)» en modo «completo»:
--   1. la factura de compra de aceite crea su entrada en el kárdex;
--   2. el kárdex a precio medio (§3.1): 5,285714 tras la segunda compra, vale 2.378,57, devolución 52,86, diferencia
--      26,43 y saldo final 255 kg y 1.347,86;
--   3. FIFO (§3.2): vale de dos lotes 2.350,00, devolución 54,00 y saldo 1.377,00;
--   4. la comparación (§3.3): consumo 4.325,71 / 4.296,00 y total 5.700,00 con los dos métodos;
--   5. el asiento del cierre de almacén: 310 D / 611 H 1.347,86 y el cuadre 4.352,14;
--   6. rechazos: un vale de 300 kg con 255 en el almacén; cambiar el método con movimientos en el año; mover un mes
--      cerrado; una compra sin factura; una devolución de más;
--   7. el enlace con costes: con el almacén activo el material sale de los vales; enero a abril no cambian;
--   8. «hasta el cierre»: el cierre lo hace quien estudia (y se puede reabrir);
--   9. RLS: otra empresa no ve ni mueve el almacén.
--  10. AF-102 (v0.82.0): el impuesto no deducible (prorrata) entra en el kárdex, repartido por base.
--  11. AF-105 (v0.82.0): con el almacén activo, el inventario del cierre rechaza la 31 / 32 y no la pide.
--  12. AF-108 (v0.83.0): con el almacén activo, el paso 8 del cierre no cuenta la 31 / 32 (queda «no aplica» o
--      «revisar»): antes se quedaba «pendiente» sin poder completarse.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'almacen@test.local'),
  ('00000000-0000-0000-0000-0000000000b2', 'ajeno@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'owner', null)
on conflict (user_id) do update set app_role = excluded.app_role, max_companies = excluded.max_companies;
create table public.ctx (k text primary key, v uuid);
grant all on public.ctx to authenticated;
create or replace function public.falla(sql text, texto text) returns boolean language plpgsql as $$
begin
  execute sql;
  return false;
exception when others then
  if sqlerrm ilike '%' || texto || '%' then return true; end if;
  raise notice 'error inesperado: %', sqlerrm;
  return false;
end $$;
grant execute on function public.falla(text, text) to authenticated;
-- Un movimiento del kárdex por su fecha y tipo
create or replace function public.mov(a jsonb, d text, k text, campo text) returns numeric language sql immutable as $$
  select (x->>campo)::numeric from jsonb_array_elements(a) x where x->>'date' = d and x->>'kind' = k;
$$;
grant execute on function public.mov(jsonb, text, text, text) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- ---------- 1. La factura de compra crea la entrada ----------
do $$ declare r jsonb; e uuid; begin
  r := erp.create_case_company('salsas_laurisilva', 'full');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('E', e);
  assert (select start_date from erp.stock_settings where company_id = e) = '2026-05-01', 'el almacén empieza en mayo';
  assert (select method from erp.stock_methods where company_id = e and year = 2026) = 'average', 'precio medio, el método de la empresa';
  assert (select count(*) from erp.stock_moves m join erp.invoices i on i.id = m.invoice_id
          where m.company_id = e and m.kind = 'purchase' and i.invoice_type = 'purchase'
            and i.external_document_no like 'DA-%') = 2, 'las dos facturas de aceite crean su entrada';
  assert (select m.qty_input from erp.stock_moves m join erp.invoices i on i.id = m.invoice_id
          where m.company_id = e and i.external_document_no = 'DA-6') = 500
     and (select m.amount_input from erp.stock_moves m join erp.invoices i on i.id = m.invoice_id
          where m.company_id = e and i.external_document_no = 'DA-6') = 2700, 'DA-6: 500 kg y 2.700 sin impuestos';
  assert (select il.quantity from erp.invoice_lines il join erp.invoices i on i.id = il.invoice_id
          where i.company_id = e and i.external_document_no = 'DA-5') = 600, 'la línea guarda la cantidad';
  -- una compra solo entra desde su factura
  assert public.falla(format('select erp.stock_post_move(%L::jsonb)', jsonb_build_object('company_id', e, 'material', 'ACEITE',
    'kind', 'purchase', 'date', '2026-05-31', 'qty', 10, 'amount', 50)), 'from the received invoice'), 'compra sin factura: no';
  -- la cuenta de la línea tiene que ser la de compras del material
  assert public.falla(format('select erp.case_invoice(%L, ''purchase'', (select id from erp.business_partners where company_id = %L and name = ''Distribuciones Ficticias Atlánticas SL''), ''2026-06-02'', ''DA-X'', ''x'', %L::jsonb)',
    e, e, '[{"account_no": "62800001", "amount": 100, "tax_code": "IGIC0", "material": "ACEITE", "quantity": 10}]'), 'is bought to account 601'),
    'material a una cuenta que no es la suya: no';
end $$;

-- ---------- 2. El kárdex a precio medio (§3.1) ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); k jsonb; mv jsonb; begin
  k := erp.stock_kardex(e, 'ACEITE', 2026, 5);
  mv := k->'moves';
  assert k->>'method' = 'average' and jsonb_array_length(mv) = 6, 'seis movimientos en mayo';
  assert public.mov(mv, '2026-05-03', 'purchase', 'avg_cost') = 5 and public.mov(mv, '2026-05-03', 'purchase', 'balance_value') = 3000, '03-05: 600 kg a 5,00';
  assert public.mov(mv, '2026-05-10', 'issue', 'amount') = 2000 and public.mov(mv, '2026-05-10', 'issue', 'balance_qty') = 200, '10-05: vale 2.000,00, quedan 200';
  assert public.mov(mv, '2026-05-15', 'purchase', 'avg_cost') = 5.285714, 'precio medio 5,285714 tras la segunda compra';
  assert public.mov(mv, '2026-05-15', 'purchase', 'balance_value') = 3700, 'saldo 3.700,00';
  assert public.mov(mv, '2026-05-20', 'issue', 'amount') = 2378.57 and public.mov(mv, '2026-05-20', 'issue', 'balance_value') = 1321.43, 'vale 2.378,57';
  assert public.mov(mv, '2026-05-25', 'return', 'amount') = 52.86 and public.mov(mv, '2026-05-25', 'return', 'unit_cost') = 5.285714
     and public.mov(mv, '2026-05-25', 'return', 'balance_value') = 1374.29, 'devolución 52,86 al precio de la salida';
  assert public.mov(mv, '2026-05-31', 'count', 'qty') = -5 and public.mov(mv, '2026-05-31', 'count', 'amount') = 26.43, 'diferencia −5 kg: 26,43';
  assert public.mov(mv, '2026-05-31', 'count', 'balance_qty') = 255 and public.mov(mv, '2026-05-31', 'count', 'balance_value') = 1347.86, 'saldo final 255 kg y 1.347,86';
  assert public.mov(mv, '2026-05-31', 'count', 'avg_cost') = 5.285714, 'el precio medio no cambia con la devolución ni con el recuento';
  assert (k#>>'{totals,consumption}')::numeric = 4325.71 and (k#>>'{totals,differences}')::numeric = 26.43, 'consumo 4.325,71 y diferencia 26,43';
  assert (select order_id from erp.stock_moves where company_id = e and kind = 'issue' limit 1) is null, 'order_id preparado y vacío';
end $$;

-- ---------- 3 y 4. FIFO (§3.2) y la comparación (§3.3), sin guardar nada ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); c jsonb; f jsonb; n int; begin
  n := (select count(*) from erp.stock_moves where company_id = e);
  c := erp.stock_compare_methods(e, 'ACEITE', 2026, 5);
  f := c->'moves_fifo';
  assert public.mov(f, '2026-05-10', 'issue', 'amount') = 2000, 'FIFO: vale 1 del lote del 03-05';
  assert public.mov(f, '2026-05-20', 'issue', 'amount') = 2350, 'FIFO: vale 2 de dos lotes 2.350,00';
  assert (select jsonb_array_length(x->'lots') from jsonb_array_elements(f) x where x->>'date' = '2026-05-20') = 2, 'el vale toma de dos lotes';
  assert public.mov(f, '2026-05-25', 'return', 'amount') = 54, 'FIFO: la devolución vuelve al lote de 5,40 (54,00)';
  assert public.mov(f, '2026-05-31', 'count', 'amount') = 27, 'FIFO: recuento −5 kg del lote de 5,40 (27,00)';
  assert public.mov(f, '2026-05-31', 'count', 'balance_value') = 1377, 'FIFO: saldo 255 × 5,40 = 1.377,00';
  assert (c#>>'{average,consumption}')::numeric = 4325.71 and (c#>>'{fifo,consumption}')::numeric = 4296, 'consumo 4.325,71 / 4.296,00';
  assert (c#>>'{average,differences}')::numeric = 26.43 and (c#>>'{fifo,differences}')::numeric = 27, 'diferencia 26,43 / 27,00';
  assert (c#>>'{average,closing_value}')::numeric = 1347.86 and (c#>>'{fifo,closing_value}')::numeric = 1377, 'almacén final 1.347,86 / 1.377,00';
  assert (c#>>'{average,total}')::numeric = 5700 and (c#>>'{fifo,total}')::numeric = 5700, 'total = compras 5.700,00 con los dos métodos';
  assert (c#>>'{difference,consumption}')::numeric = 29.71 and (c#>>'{difference,closing_value}')::numeric = -29.14
     and (c#>>'{difference,differences}')::numeric = -0.57 and (c#>>'{difference,total}')::numeric = 0, 'diferencias 29,71 / −0,57 / −29,14 / 0';
  assert (select count(*) from erp.stock_moves where company_id = e) = n and not exists (select 1 from erp.stock_lots where company_id = e),
    'comparar no guarda nada';
end $$;

-- ---------- 5. El cierre de almacén de mayo: 310 D / 611 H 1.347,86 y el cuadre ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); s jsonb; v_entry uuid; begin
  s := erp.stock_month(e, 2026, 5);
  assert s->>'status' = 'closed', 'en «completo», mayo está cerrado';
  assert (s->>'purchases_financial')::numeric = 5700 and (s->>'variation')::numeric = 1347.86, 'compras 5.700,00 y variación 1.347,86';
  assert (s#>>'{check,left}')::numeric = 4352.14 and (s#>>'{check,right}')::numeric = 4352.14 and (s#>>'{check,balanced}')::boolean,
    'cuadre: 5.700,00 − 1.347,86 = 4.352,14 = 4.325,71 + 26,43';
  assert (s->'centers'->0->>'center') = '02' and (s->'centers'->0->>'amount')::numeric = 4325.71, 'consumo del centro 02: 4.325,71';
  select entry_id into v_entry from erp.stock_months where company_id = e and year = 2026 and month = 5;
  assert (select count(*) from erp.journal_lines where entry_id = v_entry) = 2, 'un asiento de dos líneas';
  assert exists (select 1 from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id
                 where l.entry_id = v_entry and g.account_no like '310%' and l.debit = 1347.86), '310 al Debe 1.347,86';
  assert exists (select 1 from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id
                 where l.entry_id = v_entry and g.account_no like '611%' and l.credit = 1347.86), '611 al Haber 1.347,86';
  assert (select posting_date from erp.journal_entries where id = v_entry) = '2026-05-31'
     and (select status from erp.journal_entries where id = v_entry) = 'posted', 'contabilizado el 31-05';
  -- cuadre en la contabilidad: 601 − 611 del mes = 4.352,14
  assert (select sum(l.debit - l.credit) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
          join erp.gl_accounts g on g.id = l.gl_account_id
          where j.company_id = e and j.status = 'posted' and j.posting_date between '2026-05-01' and '2026-05-31'
            and (g.account_no like '601%' or g.account_no like '611%')) = 4352.14, '601 − 611 = 4.352,14';
  assert exists (select 1 from erp.case_entries where company_id = e and entry_id = v_entry and n = 33), 'el paso 33 del caso';
end $$;

-- ---------- 6. Rechazos ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  -- un vale de 300 kg con 255 en el almacén (junio: mayo está cerrado)
  assert public.falla(format('select erp.stock_post_move(%L::jsonb)', jsonb_build_object('company_id', e, 'material', 'ACEITE',
    'kind', 'issue', 'date', '2026-06-01', 'qty', 300, 'center', '02')), 'Not enough stock'), 'vale de 300 kg con 255: no';
  -- en un mes cerrado no entra nada
  assert public.falla(format('select erp.stock_post_move(%L::jsonb)', jsonb_build_object('company_id', e, 'material', 'ACEITE',
    'kind', 'issue', 'date', '2026-05-31', 'qty', 1, 'center', '02')), 'is closed'), 'mayo cerrado: no';
  -- cambiar el método con movimientos en el año
  assert public.falla(format('select erp.save_stock_settings(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026, 'method', 'fifo')),
    'cannot change in a year'), 'cambiar a FIFO en 2026: no';
  assert public.falla(format('select erp.save_stock_settings(%L::jsonb)', jsonb_build_object('company_id', e, 'year', 2026, 'method', 'lifo')),
    'LIFO is not allowed'), 'LIFO: no';
  -- para el año siguiente, sí
  perform erp.save_stock_settings(jsonb_build_object('company_id', e, 'year', 2027, 'method', 'fifo'));
  assert (select method from erp.stock_methods where company_id = e and year = 2027) = 'fifo'
     and (select method from erp.stock_methods where company_id = e and year = 2026) = 'average', 'FIFO desde 2027';
  -- el vale va a un centro de producción; la devolución, no más de lo que salió
  assert public.falla(format('select erp.stock_post_move(%L::jsonb)', jsonb_build_object('company_id', e, 'material', 'ACEITE',
    'kind', 'issue', 'date', '2026-06-01', 'qty', 1, 'center', '90')), 'production centre'), 'vale a administración: no';
  assert public.falla(format('select erp.stock_post_move(%L::jsonb)', jsonb_build_object('company_id', e, 'material', 'ACEITE',
    'kind', 'return', 'date', '2026-06-01', 'qty', 441, 'return_of',
    (select id from erp.stock_moves where company_id = e and kind = 'issue' and move_date = '2026-05-20'))), 'left to return'),
    'devolver más de lo que queda del vale: no';
  -- un vale en junio que sí cabe, y no se puede poner otro con fecha anterior
  perform erp.stock_post_move(jsonb_build_object('company_id', e, 'material', 'ACEITE', 'kind', 'issue', 'date', '2026-06-10', 'qty', 100, 'center', '02'));
  assert public.falla(format('select erp.stock_post_move(%L::jsonb)', jsonb_build_object('company_id', e, 'material', 'ACEITE',
    'kind', 'issue', 'date', '2026-06-05', 'qty', 1, 'center', '02')), 'date order'), 'el kárdex va en orden de fecha';
  assert (erp.stock_kardex(e, 'ACEITE', 2026, 6)->'moves'->0->>'amount')::numeric = 528.57, 'junio: 100 kg × 5,285714 = 528,57';
end $$;

-- ---------- 7. El enlace con costes (funciones internas: sin rol) ----------
reset role;
do $$ declare e uuid := (select v from public.ctx where k = 'E'); m uuid; i jsonb; begin
  assert not erp.stock_active(e, 2026, 4) and erp.stock_active(e, 2026, 5), 'activo desde mayo, no en abril';
  assert not erp.entry_is_manual((select entry_id from erp.stock_months where company_id = e and month = 5)), 'el asiento del cierre de almacén no es manual';
  -- abril no cambia: los materiales siguen saliendo del parte
  m := (select id from erp.cost_months where company_id = e and year = 2026 and month = 4);
  assert (select sum(x.amount) from erp.cost_month_inputs(m) x where x.concept = 'material') = 14260, 'abril: materiales 14.260 del parte';
  assert not exists (select 1 from erp.cost_month_inputs(m) x where x.source like 'stock%'), 'abril: nada del almacén';
  -- un parte de mayo (sin calcular): el material sale de los vales y la diferencia de inventario va fuera del producto
  insert into erp.cost_months (company_id, year, month) values (e, 2026, 5) returning id into m;
  insert into erp.cost_inputs (month_id, company_id, center_id, account, concept, description, amount)
  select m, e, c.id, '601', 'material', 'Material escrito a mano', 999 from erp.cost_centers c where c.company_id = e and c.code = '02';
  select jsonb_agg(to_jsonb(x)) into i from erp.cost_month_inputs(m) x where x.source in ('parte', 'stock', 'stock_difference');
  assert not exists (select 1 from jsonb_array_elements(i) x where x->>'source' = 'parte' and x->>'concept' = 'material'), 'mayo: lo escrito a mano no cuenta';
  assert exists (select 1 from jsonb_array_elements(i) x where x->>'source' = 'stock' and (x->>'amount')::numeric = 4325.71
                 and x->>'account' = '601' and x->>'product_id' is null), 'mayo: vales del centro 02, 4.325,71';
  assert exists (select 1 from jsonb_array_elements(i) x where x->>'source' = 'stock_difference' and (x->>'amount')::numeric = 26.43
                 and x->>'concept' = 'other'), 'mayo: diferencia 26,43 como gasto del periodo';
  delete from erp.cost_months where id = m;
end $$;
set role authenticated;

-- ---------- 8. «Hasta el cierre»: el cierre lo hace quien estudia ----------
do $$ declare r jsonb; e uuid; s jsonb; v_no int; begin
  r := erp.create_case_company('salsas_laurisilva', 'until_closing');
  e := (r->>'company_id')::uuid;
  insert into public.ctx values ('H', e);
  s := erp.stock_month(e, 2026, 5);
  assert s->>'status' = 'open' and (s#>>'{check,balanced}')::boolean and (s->>'previous_closed')::boolean, 'mayo abierto y listo para cerrar';
  r := erp.stock_close_month(e, 2026, 5);
  assert (r->>'variation')::numeric = 1347.86, 'lo cierra quien estudia: 1.347,86';
  assert public.falla(format('select erp.stock_close_month(%L, 2026, 5)', e), 'already closed'), 'no se cierra dos veces';
  r := erp.stock_reopen_month(e, 2026, 5);
  assert (erp.stock_month(e, 2026, 5)->>'status') = 'open', 'reabierto';
  assert (select reverse_entry_id from erp.stock_months where company_id = e and month = 5) is not null, 'con su contraasiento';
  r := erp.stock_close_month(e, 2026, 5);
  assert (erp.stock_month(e, 2026, 5)->>'status') = 'closed', 'y se cierra otra vez';
  -- junio no se cierra si falta mayo… aquí mayo está cerrado, así que junio sí (sin movimientos ni asiento)
  r := erp.stock_close_month(e, 2026, 6);
  assert r->>'entry_no' is null, 'junio sin variación: sin asiento';
end $$;

-- ---------- 10. AF-102 (v0.82.0): el impuesto no deducible es precio de compra y entra en el kárdex ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); dist uuid; f uuid; begin
  select id into dist from erp.business_partners where company_id = e and name = 'Distribuciones Ficticias Atlánticas SL';
  -- prorrata provisional del 80 %: de cada IGIC soportado se deduce el 80 %; el 20 % es más coste
  perform erp.set_pro_rata(e, 'IGIC', 2026, 80);
  f := erp.case_invoice(e, 'purchase', dist, '2026-06-20', 'DA-AF1', 'Aceite con prorrata',
    '[{"account_no": "60100001", "amount": 1000, "tax_code": "IGIC7", "material": "ACEITE", "quantity": 200}]');
  assert (select amount_input from erp.stock_moves where invoice_id = f) = 1014, 'base 1.000 + IGIC no deducible 14 (70 × 20 %)';
  -- dos líneas del mismo tipo: los 14 € se reparten por base (600 y 400 → 8,40 y 5,60)
  f := erp.case_invoice(e, 'purchase', dist, '2026-06-21', 'DA-AF2', 'Aceite en dos líneas',
    '[{"account_no": "60100001", "amount": 600, "tax_code": "IGIC7", "material": "ACEITE", "quantity": 120},
      {"account_no": "60100001", "amount": 400, "tax_code": "IGIC7", "material": "ACEITE", "quantity": 80}]');
  assert (select array_agg(amount_input order by invoice_line) from erp.stock_moves where invoice_id = f) = array[608.40, 405.60]::numeric[], 'repartido por base: 608,40 y 405,60';
  -- compras y almacén cuadran: la 601 recoge lo mismo que entra en el kárdex
  assert (erp.stock_month(e, 2026, 6)#>>'{purchases_kardex}')::numeric = (erp.stock_month(e, 2026, 6)#>>'{purchases_financial}')::numeric, 'la 601 y el kárdex cuadran';
  -- sin prorrata, nada cambia: el kárdex recibe la base
  perform erp.set_pro_rata(e, 'IGIC', 2026, null);
  f := erp.case_invoice(e, 'purchase', dist, '2026-06-22', 'DA-AF3', 'Aceite sin prorrata',
    '[{"account_no": "60100001", "amount": 500, "tax_code": "IGIC7", "material": "ACEITE", "quantity": 100}]');
  assert (select amount_input from erp.stock_moves where invoice_id = f) = 500, 'sin prorrata: la base';
end $$;

-- ---------- 11. AF-105 (v0.82.0): con el almacén activo, el inventario del cierre no toca la 31 / 32 ----------
do $$ declare e uuid := (select v from public.ctx where k = 'E'); v_acc text; v_msg text; begin
  select account_no into v_acc from erp.gl_accounts where company_id = e and account_type = 'posting' and account_no like '310%' order by 1 limit 1;
  assert public.falla(format('select erp.post_inventory(%L::jsonb)', jsonb_build_object('company_id', e, 'count_date', '2026-12-31',
    'lines', jsonb_build_array(jsonb_build_object('account_no', v_acc, 'final_value', 1000)))), 'warehouse close'),
    'la 31 con el almacén activo: no (ya la recoge el cierre de almacén)';
  -- y no se pide: el aviso de cuentas que faltan no nombra la 310
  begin
    perform erp.post_inventory(jsonb_build_object('company_id', e, 'count_date', '2026-12-31',
      'lines', jsonb_build_array(jsonb_build_object('account_no', (select account_no from erp.gl_accounts where company_id = e and account_type = 'posting' and account_no like '350%' limit 1), 'final_value', 0))));
  exception when others then v_msg := sqlerrm;
  end;
  assert v_msg is null or v_msg not like '%' || v_acc || '%', 'la 310 no se pide en el inventario: ' || coalesce(v_msg, '');
end $$;

-- ---------- 12. AF-108 (v0.83.0): con el almacén activo, el paso 8 del cierre no cuenta la 31 / 32 ----------
do $$ declare o uuid; st text; begin
  insert into erp.companies (name, industry, tax_territory, created_by)
  values ('Almacén Sin Otras Existencias (ficticia)', 'manufacturing', 'canary_islands', auth.uid()) returning id into o;
  perform erp.create_fiscal_year(o, 2026);
  perform erp.create_posting_account(o, '31000001', 'Materias primas');
  select status into st from erp.closing_checklist(o, 2026) where step = 8;
  assert st = 'pending', 'sin almacén, la 31 se cuenta en el inventario del cierre: ' || st;
  perform erp.save_stock_settings(jsonb_build_object('company_id', o, 'start_date', '2026-01-01', 'year', 2026, 'method', 'average'));
  select status into st from erp.closing_checklist(o, 2026) where step = 8;
  assert st = 'na', 'con el almacén activo y sin compras: no aplica (antes «pendiente» sin poder completarse): ' || st;
  assert (select (detail->>'stock_active')::boolean from erp.closing_checklist(o, 2026) where step = 8), 'el detalle dice que el almacén está activo';
  perform erp.create_posting_account(o, '60100001', 'Compras de materias primas');
  perform erp.create_posting_account(o, '57200001', 'Banco');
  perform erp.case_entry(o, '2026-03-01', 'Compra', '[["60100001", 100, 0], ["57200001", 0, 100]]');
  select status into st from erp.closing_checklist(o, 2026) where step = 8;
  assert st = 'review', 'con compras de aprovisionamientos: revisar: ' || st;
  -- con otras existencias (33) sigue pendiente: esas sí van al inventario del cierre
  perform erp.create_posting_account(o, '33000001', 'Productos en curso');
  select status into st from erp.closing_checklist(o, 2026) where step = 8;
  assert st = 'pending', 'con la 33, pendiente: ' || st;
end $$;

-- ---------- 9. RLS: otra empresa no ve ni mueve el almacén ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare e uuid := (select v from public.ctx where k = 'E'); begin
  assert not exists (select 1 from erp.materials where company_id = e), 'RLS: no ve los materiales';
  assert not exists (select 1 from erp.stock_moves where company_id = e), 'RLS: no ve el kárdex';
  assert not exists (select 1 from erp.stock_months where company_id = e), 'RLS: no ve los cierres';
  assert erp.stock_overview(e) is null, 'RLS: sin resumen';
  assert public.falla(format('select erp.stock_kardex(%L, ''ACEITE'', 2026, 5)', e), 'no permission'), 'RLS: sin kárdex';
  assert public.falla(format('select erp.stock_compare_methods(%L, ''ACEITE'', 2026, 5)', e), 'no permission'), 'RLS: sin comparación';
  assert public.falla(format('select erp.stock_post_move(%L::jsonb)', jsonb_build_object('company_id', e, 'material', 'ACEITE',
    'kind', 'issue', 'date', '2026-06-30', 'qty', 1, 'center', '02')), 'No permission'), 'RLS: no mueve el almacén';
  assert public.falla(format('select erp.stock_count(%L::jsonb)', jsonb_build_object('company_id', e, 'material', 'ACEITE',
    'date', '2026-06-30', 'counted', 1)), 'No permission'), 'RLS: no cuenta';
  assert public.falla(format('select erp.stock_reopen_month(%L, 2026, 5)', e), 'no permission'), 'RLS: no reabre';
end $$;

select 'FASE 104 OK' as resultado;
