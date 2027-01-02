-- =====================================================================
-- PRUEBAS FASE 136 · Lopi lee los impuestos ya calculados (migración 0154 · v1.20.0 · ADR 0130)
-- ---------------------------------------------------------------------
--   1. permisos y solo lectura; 2. los plazos oficiales; 3. el hotel al cierre: la deuda es el saldo de la 475, por impuesto y plazo;
--   4. a mitad de año: lo pagado no sale como deuda y el trimestre en curso, aparte; 5. un trimestre sin liquidar y uno vencido;
--   6. empresa con el año cerrado: a favor, Sociedades contabilizado y el año siguiente no duplica; 7. inglés y tamaño.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a1', 'dueno@test.local'), ('00000000-0000-0000-0000-0000000000b1', 'otro@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'owner', 9)
on conflict (user_id) do update set app_role = excluded.app_role, max_companies = excluded.max_companies;
create table public.ctx (k text primary key, v uuid);
grant all on public.ctx to authenticated;
create or replace function public.e(k text) returns uuid language sql stable as $$ select c.v from public.ctx c where c.k = $1 $$;
create or replace function public.pide(p_args jsonb, p_company text default 'hotel', p_year int default 2026) returns jsonb language sql stable as $$ select erp.chat_tool(public.e(p_company), p_year, 'impuestos', p_args) $$;
create or replace function public.saldo(p_company text, p_year int, p_date date, p_prefix text) returns numeric language sql stable as $$
  select coalesce(sum(b.credit_balance - b.debit_balance), 0) from erp.trial_balance(public.e(p_company), p_year, null, p_date) b where b.account_no like p_prefix || '%' $$;
create or replace procedure public.ser(p text) language plpgsql as $$
begin
  if p is null then reset role; perform set_config('request.jwt.claim.sub', '', false); return; end if;
  execute 'set role authenticated'; perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000' || p, false);
end $$;
grant execute on procedure public.ser(text) to authenticated;

call public.ser('a1');
insert into public.ctx select k, (erp.create_case_company(c, 'full')->>'company_id')::uuid from (values ('hotel', 'cardon_azul'), ('taller', 'taller_atlantico'), ('salsas', 'salsas_laurisilva')) t(k, c);
select format('select erp.case_continue(%L, 3)', public.e('hotel')) from generate_series(1, 5) \gexec

\echo '1. Permisos y solo lectura'
do $$ declare f text; begin
  foreach f in array array['erp.chat_taxes(uuid,int,date,boolean)', 'erp.tax_due_date(text,date)', 'erp.chat_money(numeric,boolean)'] loop
    assert not has_function_privilege('authenticated', f, 'execute') and not has_function_privilege('anon', f, 'execute'), 'la interna, solo desde chat_tool: ' || f;
    assert (select p.provolatile <> 'v' from pg_proc p where p.oid = f::regprocedure), 'no escribe: ' || f;
  end loop;
end $$;
call public.ser('b1');
do $$ begin perform public.pide('{}'); assert false, 'la empresa de otro'; exception when raise_exception then assert sqlerrm = 'chat_denied', sqlerrm; end $$;
call public.ser('a1');
do $$ begin perform public.pide('{"fecha":"2025-06-30"}'); assert false, 'fecha de otro ejercicio'; exception when raise_exception then assert sqlerrm = 'chat_bad_args', sqlerrm; end $$;

\echo '2. Los plazos oficiales'
call public.ser(null);
do $$ begin
  assert (select array_agg(erp.tax_due_date(f, d::date) order by n) from (values (1, '420', '2026-03-31'), (2, '420', '2026-06-30'), (3, '420', '2026-09-30'), (4, '420', '2026-12-31')) t(n, f, d))
    = array['2026-04-20', '2026-07-20', '2026-10-20', '2027-01-31']::date[], '420: el 4.º trimestre, todo enero';
  assert erp.tax_due_date('303', '2026-12-31') = '2027-01-30' and erp.tax_due_date('303', '2026-03-31') = '2026-04-20', '303';
  assert erp.tax_due_date('111', '2026-12-31') = '2027-01-20' and erp.tax_due_date('115', '2026-12-31') = '2027-01-20', 'las retenciones no tienen más días en enero';
  assert erp.tax_due_date('200', '2026-12-31') = '2027-07-25' and erp.tax_due_date('200', '2026-06-30') = '2027-01-25', '200: 6 meses y 25 días';
end $$;
call public.ser('a1');

\echo '3. El hotel al cierre'
do $$ declare r jsonb := public.pide('{}'); begin
  assert r = public.pide('{"fecha":"2026-12-31"}'), 'sin fecha, el último día con asientos';
  assert (r->>'deuda_total')::numeric = 130613.10 and (r->>'deuda_total')::numeric = public.saldo('hotel', 2026, '2026-12-31', '475'), 'la deuda es el saldo de la 475: ' || (r->>'deuda_total');
  assert (select jsonb_agg(jsonb_build_array(f->'impuesto', f->'modelo', f->'periodo', f->'pendiente', f->'ultimo_dia')) from jsonb_array_elements(r->'filas') f where (f->>'pendiente')::numeric > 0)
    = '[["IGIC", "420", "4T 2026", 76919.10, "2027-01-31"], ["retenciones (IRPF)", "111", "4T 2026", 53694.00, "2027-01-20"]]', r->>'filas';
  assert r->>'en_una_frase' ~ '^A 31/12/2026 se deben a Hacienda 130\.613,10 €: 76\.919,10 € de IGIC \(4T 2026, hasta el 31/01/2027\); 53\.694,00 € de retenciones', r->>'en_una_frase';
  assert (select array_agg((x->>'resultado')::numeric) from jsonb_array_elements(r->'liquidaciones_igic') x) = array[77707.09, 66018.82, 73387.43, 76919.10], r->>'liquidaciones_igic';
  -- Sociedades está calculado y no es deuda todavía: se dice aparte y no se suma
  assert r#>>'{impuesto_sobre_beneficios,estado}' ~ 'sin contabilizar' and (r#>>'{impuesto_sobre_beneficios,resultado}')::numeric = (erp.corporate_tax_calc(public.e('hotel'), 2026)->>'differential')::numeric, r->>'impuesto_sobre_beneficios';
  assert r->>'pantalla' = 'settlement' and r->>'fuente' = 'Impuestos calculados por el ERP, 31/12/2026' and not r ?| array['fuera_de_plazo', 'sin_liquidar', 'trimestre_en_curso'], r::text;
end $$;

\echo '4. A mitad de año'
do $$ declare r jsonb := public.pide('{"fecha":"2026-07-15"}'); d date; begin
  assert (r->>'deuda_total')::numeric = 119712.82 and r#>>'{filas,0,ultimo_dia}' = '2026-07-20' and r#>>'{filas,0,situacion}' = 'por pagar', r::text;
  assert (r#>>'{trimestre_en_curso,diferencia_hasta_ese_dia}')::numeric > 0 and r#>>'{trimestre_en_curso,nota}' ~ 'todavía no es una deuda' and not r ? 'impuesto_sobre_beneficios', r->>'trimestre_en_curso';
  r := public.pide('{"fecha":"2026-07-21"}');
  assert (r->>'deuda_total')::numeric = 0 and r->>'en_una_frase' = 'A 21/07/2026 no hay deuda con Hacienda en la contabilidad.', 'lo pagado el día 20 ya no se debe: ' || (r->>'en_una_frase');
  -- todos los meses: el total es el saldo de la 475 y la suma de lo pendiente
  for d in select (date_trunc('month', x) + interval '1 month - 1 day')::date from generate_series('2026-01-01'::date, '2026-12-01', '1 month') x loop
    r := public.pide(jsonb_build_object('fecha', d));
    assert (r->>'deuda_total')::numeric = public.saldo('hotel', 2026, d, '475') and (r->>'deuda_total')::numeric = (select coalesce(sum((f->>'pendiente')::numeric), 0) from jsonb_array_elements(r->'filas') f), d || ': ' || (r->>'deuda_total');
  end loop;
end $$;

\echo '5. Un trimestre sin liquidar y uno vencido'
begin;
do $$ declare r jsonb; begin
  perform erp.cancel_tax_settlement((select t.id from erp.tax_settlements t where t.company_id = public.e('hotel') and t.quarter = 4 and t.status = 'posted'));
  r := public.pide('{}');
  assert (r->>'deuda_total')::numeric = 53694.00 and r#>>'{sin_liquidar,0,trimestre}' = '4T 2026' and (r#>>'{sin_liquidar,0,resultado}')::numeric = 76919.10 and r#>>'{sin_liquidar,0,ultimo_dia}' = '2027-01-31', r::text;
  assert r->>'en_una_frase' ~ 'Falta por liquidar, de IGIC: 4T 2026, 76\.919,10 € a pagar hasta el 31/01/2027\.$', r->>'en_una_frase';
end $$;
rollback;
-- la fábrica recién cargada no ha liquidado nada: la 475 sola se quedaría corta, y se dice
do $$ declare r jsonb := public.pide('{"fecha":"2026-12-31"}', 'salsas'); begin
  -- 0164: los 1.785,33 están retenidos en cuatro facturas y dos nóminas sin pagar. Están en la 4751, pero aún no se deben (RIRPF, art. 78.1)
  assert public.saldo('salsas', 2026, '2026-12-31', '475') = 1785.33 and (r->>'deuda_total')::numeric = 0 and not r ? 'fuera_de_plazo' and (r#>>'{retenido_sin_pagar,total}')::numeric = 1785.33
     and r->>'en_una_frase' ~ 'Hay 1\.785,33 € más retenidos en documentos sin pagar: .* aún no se deben', r::text;
  assert jsonb_array_length(r->'sin_liquidar') = 4 and r->>'en_una_frase' ~ '1T 2026, 1\.753,08 € a pagar hasta el 20/04/2026; .*3T 2026, 141,12 € a compensar', r->>'en_una_frase';
end $$;

\echo '6. Con el año cerrado'
do $$ declare c uuid := public.e('salsas'); r jsonb; n jsonb; q int; begin
  for q in 1..4 loop perform erp.post_tax_settlement(c, 'IGIC', 2026, q); end loop;
  perform erp.corporate_tax_prepare(c, 2026); perform erp.corporate_tax_post(c, 2026); perform erp.close_fiscal_year(c, 2026, true);
  r := public.pide('{}', 'salsas');
  assert (r->>'deuda_total')::numeric = public.saldo('salsas', 2026, null, '475') - 1785.33 and (r->>'deuda_total')::numeric > 4000 and r#>>'{a_favor,0,concepto}' = 'IGIC a compensar' and (r#>>'{a_favor,0,importe}')::numeric = 702.24, r::text;
  assert r#>>'{impuesto_sobre_beneficios,estado}' = 'contabilizado' and r->>'en_una_frase' ~ '€ de impuesto sobre beneficios \(2026, hasta el 25/07/2027\)' and r->>'en_una_frase' !~ 'Aparte|Falta', r->>'en_una_frase';
  assert r#>>'{liquidaciones_igic,2,sale}' = 'a compensar', r->>'liquidaciones_igic';
  -- el asiento de apertura repite lo que se debía: no se cuenta dos veces ni se pierde de qué trimestre es
  n := public.pide('{}', 'salsas', 2027);
  assert (n->>'deuda_total')::numeric = public.saldo('salsas', 2027, (n->>'hasta')::date, '475') - 1785.33 and exists (select 1 from jsonb_array_elements(n->'filas') f where f->>'periodo' = '2T 2026' and f->>'impuesto' = 'IGIC' and (f->>'pendiente')::numeric = 2388.33), n::text;
end $$;

\echo '7. Inglés y tamaño'
do $$ declare r jsonb; c text; i text; begin
  r := public.pide('{"idioma":"en"}');
  assert r->>'en_una_frase' ~ '^At 31/12/2026, €130,613\.10 is owed to the tax office: €76,919\.10 of IGIC \(Q4 2026, until 31/01/2027\)' and r#>>'{filas,0,situacion}' = 'to be paid', r->>'en_una_frase';
  foreach c in array array['hotel', 'taller', 'salsas'] loop foreach i in array array['es', 'en'] loop
    r := public.pide(jsonb_build_object('idioma', i), c);
    assert length(r::text) <= 6000 and not r ? 'truncated', format('%s %s: %s', c, i, length(r::text));
  end loop; end loop;
end $$;
\echo 'FASE 136 OK'
