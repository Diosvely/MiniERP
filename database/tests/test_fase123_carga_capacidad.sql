-- =====================================================================
-- PRUEBAS FASE 123 · Carga y capacidad en personas (migración 0139 · v1.0.0 · ADR 0111)
-- ---------------------------------------------------------------------
-- Diseño v1.0.0 (24-12-2026, §6). Con la fábrica de salsas y la asesoría de los casos:
--   1. las fórmulas puras;
--   2. la capacidad: exacta a 15-03-2027 (§3.1) y 960 = 960 el día 1, antes de saberse la baja;
--   3. las salidas: exactas con la norma (§3.2) y con el ritmo real. Donde la cuenta del diseño mezclaba las dos lecturas, se
--      comprueban las dos cifras: +491,50 contra la pérdida de la norma y +143,10 contra la suya;
--   4. el tope de 80 horas extra: quien lleva 75 solo admite 5 más; el aviso desde 70; el descanso entre jornadas;
--   5. el plus: 48,75 cajas, 24,38 € (32,18 con Seguridad Social), y en la nómina de marzo cotiza y lleva retención;
--   6. la asesoría: las horas facturables que faltan con un júnior de baja;
--   7. el concurso del caso: 2026 cierra con patrimonio positivo, y el del cliente que más debe lo dejaba en negativo;
--   8. nada de esto crea asientos, salvo el plus, y lo hace la nómina;
--   9. los tipos provisionales;  10. errores;  11. RLS y borrado.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'fabrica@test.local'),
  ('00000000-0000-0000-0000-0000000000b2', 'ajeno@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'member', 9)
on conflict (user_id) do update set max_companies = excluded.max_companies;
create table public.ctx (k text primary key, v uuid);
create table public.num (k text primary key, n numeric);
grant all on public.ctx, public.num to authenticated;
create or replace function public.falla(sql text, texto text) returns boolean language plpgsql as $$
begin
  execute sql;
  return false;
exception when others then
  if sqlerrm ilike '%' || texto || '%' then return true; end if;
  raise notice 'error inesperado: %', sqlerrm;
  return false;
end $$;
create or replace function public.e(k text) returns uuid language sql stable as $$ select c.v from public.ctx c where c.k = $1 $$;
-- La persona de la plantilla de la fábrica, por su nombre
create or replace function public.per(nombre text) returns uuid language sql stable as $$
  select w.id from erp.workforce_people w join erp.employees x on x.id = w.employee_id where w.company_id = public.e('S') and x.name = nombre;
$$;
grant execute on function public.falla(text, text), public.e(text), public.per(text) to authenticated;

\echo '1. Las fórmulas puras'
do $$ declare v record; begin
  assert erp.capacity_share(95, array[70, 70, 70, 70, 70]) = array[19, 19, 19, 19, 19]::numeric[], 'a partes iguales';
  assert erp.capacity_share(95, array[5, 70, 70, 70, 70]) = array[5, 22.5, 22.5, 22.5, 22.5]::numeric[], 'quien solo admite 5 hace 5; el resto, entre las demás';
  assert erp.capacity_share(100, array[5, 10, 0]) = array[5, 10, 0]::numeric[], 'y si no cabe, hasta donde se llega';
  assert erp.capacity_overtime_cost(95, 12, 125, 32) = 1881.00 and erp.capacity_overtime_cost(75, 12, 125, 32) = 1485.00 and erp.capacity_overtime_cost(15, 12, 125, 32) = 297.00, 'horas extra: 1.881, 1.485 y 297';
  select * into v from erp.capacity_temp_cost(11, 8, 12, 32, 17, 12);
  assert v.pay = 1393.92 and v.severance = 53.65 and v.total = 1447.57, 'temporal: ' || v::text;
  assert erp.capacity_over_norm(1330, 1330 * 0.32, 410) = 48.75, 'por encima de la norma: 48,75';
  assert erp.capacity_over_norm(1000, 320, 400) = 0, 'por debajo de la norma no hay plus (ni descuento)';
end $$;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset
insert into public.ctx values ('S', (erp.create_case_company('salsas_laurisilva', 'full')->>'company_id')::uuid), ('M', (erp.create_case_company('mareta_alta', 'full')->>'company_id')::uuid);
select format('select erp.case_continue(%L, 1)', c.v) from public.ctx c, generate_series(1, 4) where c.k = 'S' \gexec
select format('select erp.case_continue(%L, 3)', c.v) from public.ctx c, generate_series(1, 5) where c.k = 'M' \gexec
reset role;
insert into public.num select 'asientos', count(*) from erp.journal_entries;
set role authenticated;
do $$ begin
  assert (erp.flash_case_setup(public.e('S'))->>'ready')::boolean and (erp.flash_case_setup(public.e('S'))->>'ready')::boolean, 'dos veces';
  assert (erp.flash_case_setup(public.e('M'))->>'ready')::boolean;
  assert (select count(*) from erp.workforce_people where company_id = public.e('S')) = 6 and (select count(*) from erp.workforce_people where company_id = public.e('M')) = 6, 'seis y seis, sin repetir';
end $$;

\echo '2. La capacidad'
do $$ declare b jsonb; p jsonb; begin
  b := erp.capacity_balance(public.e('S'));   -- la fecha del caso
  p := b->'total';
  assert b->>'date' = '2027-03-15' and (b->>'days_left')::int = 11 and (p->>'left')::numeric = 1670, b::text;
  assert (p->>'people')::int = 5 and (p->>'total')::int = 6 and (p->>'capacity')::numeric = 440, 'cinco de seis: 440 horas';
  assert (p#>>'{norm,hours}')::numeric = 534.40 and (p#>>'{norm,missing}')::numeric = 94.40, 'con la norma: 534,40; faltan 94,40';
  assert (p#>>'{real,hours}')::numeric = 514.81 and (p#>>'{real,missing}')::numeric = 74.81, 'con el ritmo real: 514,81; faltan 74,81';
  assert b#>>'{posts,0,norm,hours_unit}' = '0.3200' and b#>>'{posts,0,real,hours_unit}' = '0.3083', b->>'posts';
  assert b#>>'{absent,0,name}' = 'Nauzet' and b#>>'{absent,0,reason}' = 'sick' and b#>>'{absent,0,from}' = '2027-03-15', b->>'absent';
  -- el día 1, antes de saberse la baja: 6 × 8 × 20
  p := erp.capacity_balance(public.e('S'), '2027-03-01')->'total';
  assert (p->>'left')::numeric = 3000 and (p->>'capacity')::numeric = 960 and (p#>>'{norm,hours}')::numeric = 960 and (p#>>'{norm,missing}')::numeric = 0 and p->'real' = 'null'::jsonb, 'el mes empezaba a cero: ' || p::text;
end $$;

\echo '3. Las salidas'
do $$ declare o jsonb; n jsonb; r jsonb; begin
  o := erp.capacity_options(public.e('S'), '2027-03-15'); n := o#>'{readings,norm,options}'; r := o#>'{readings,real,options}';
  -- con la norma
  assert (n#>>'{A,hours}')::numeric = 95 and (n#>>'{A,cost}')::numeric = 1881.00 and (n#>>'{A,result}')::numeric = 95.50 and (n#>>'{A,fits}')::boolean, 'A: ' || (n->>'A');
  assert (select bool_and((x->>'hours')::numeric = 19 and (x->>'before')::numeric = 10 and (x->>'after')::numeric = 29 and x->>'warning' is null) and count(*) = 5 from jsonb_array_elements(n#>'{A,people}') x), '19 cada una; llevaban 10';
  assert (n#>>'{B,gross}')::numeric = 1056 and (n#>>'{B,pay}')::numeric = 1393.92 and (n#>>'{B,severance}')::numeric = 53.65 and (n#>>'{B,calendar_days}')::int = 17
     and (n#>>'{B,productive_hours}')::numeric = 80 and (n#>>'{B,overtime,hours}')::numeric = 15 and (n#>>'{B,overtime,cost}')::numeric = 297.00
     and (n#>>'{B,cost}')::numeric = 1744.57 and (n#>>'{B,result}')::numeric = 231.93, 'B: ' || (n->>'B');
  assert (n#>>'{C,lost,units}')::numeric = 295 and (n#>>'{C,lost,amount}')::numeric = 1976.50 and n#>>'{C,lost,items,0,label}' = 'Mojo rojo' and (n#>>'{C,lost,items,0,margin}')::numeric = 6.70, 'C: ' || (n->>'C');
  -- con el ritmo real: 75 horas. El diseño las compara con lo que se pierde con la norma (491,50); con su misma lectura son 143,10
  assert (r#>>'{A,hours}')::numeric = 75 and (r#>>'{A,cost}')::numeric = 1485.00 and (n#>>'{C,lost,amount}')::numeric - (r#>>'{A,cost}')::numeric = 491.50, 'A real: ' || (r->>'A');
  assert (r#>>'{C,lost,units}')::numeric = 243 and (r#>>'{C,lost,amount}')::numeric = 1628.10 and (r#>>'{A,result}')::numeric = 143.10, 'C real: ' || (r->>'C');
  assert (r#>>'{B,overtime,hours}')::numeric = 0 and (r#>>'{B,cost}')::numeric = 1447.57 and (r#>>'{B,result}')::numeric = 180.53, 'B real, sin horas extra: ' || (r->>'B');
  -- lo que cuesta fiarse de la lectura que no era
  assert o->'mistake' @> '{"low": "real", "high": "norm", "low_hours": 75, "high_hours": 95, "short": {"units": 61, "amount": 408.70}, "over": {"hours": 20, "amount": 396.00}}'::jsonb, o->>'mistake';
  -- los parámetros se pueden probar sin guardarlos
  o := erp.capacity_options(public.e('S'), '2027-03-15', '{"overtime_pct": 150}');
  assert (o#>>'{readings,norm,options,A,cost}')::numeric = 2257.20 and (o#>>'{readings,norm,options,A,result}')::numeric = -280.70, 'al 150 % las extras ya no compensan';
  assert (select overtime_pct from erp.capacity_settings where company_id = public.e('S')) = 125, 'y no se guarda';
  -- el día 1 no falta nadie: ninguna salida hace falta
  o := erp.capacity_options(public.e('S'), '2027-03-01');
  assert (o#>>'{readings,norm,options,A,hours}')::numeric = 0 and o#>>'{readings,norm,options,B,why}' = 'not_needed' and o#>'{readings,real}' = 'null'::jsonb, o->>'readings';
  -- el último día no da tiempo a contratar y formar
  o := erp.capacity_options(public.e('S'), '2027-03-31');
  assert o#>>'{readings,norm,options,B,why}' = 'no_days', o#>>'{readings,norm,options,B}';
end $$;

\echo '4. El tope de las horas extra'
reset role;
-- Marta lleva 75 en el año; Jorge, 60
update erp.payroll_hours h set extra_hours = case when period = '2027-01-31' then 70 else 5 end where h.company_id = public.e('S') and h.employee_id = (select id from erp.employees where company_id = public.e('S') and name = 'Marta') and h.period in ('2027-01-31', '2027-02-28');
update erp.payroll_hours h set extra_hours = case when period = '2027-01-31' then 55 else 5 end where h.company_id = public.e('S') and h.employee_id = (select id from erp.employees where company_id = public.e('S') and name = 'Jorge') and h.period in ('2027-01-31', '2027-02-28');
set role authenticated;
do $$ declare a jsonb; x jsonb; begin
  a := erp.capacity_options(public.e('S'), '2027-03-15')#>'{readings,norm,options,A}';
  x := (select y from jsonb_array_elements(a->'people') y where y->>'name' = 'Marta');
  assert (x->>'before')::numeric = 75 and (x->>'room')::numeric = 5 and (x->>'hours')::numeric = 5 and (x->>'after')::numeric = 80 and x->>'warning' = 'cap', 'Marta: solo 5 más. ' || x::text;
  x := (select y from jsonb_array_elements(a->'people') y where y->>'name' = 'Jorge');
  assert (x->>'after')::numeric = 80 and x->>'warning' = 'cap', 'Jorge, hasta 80: ' || x::text;
  assert (a->>'fits')::boolean and (select sum((y->>'hours')::numeric) from jsonb_array_elements(a->'people') y) = 95 and (a->>'cost')::numeric = 1881.00, 'las otras tres hacen el resto: ' || a::text;
  -- con un tope de 30 para todas no cabe: avisa y dice qué se pierde
  a := erp.capacity_options(public.e('S'), '2027-03-15', '{"overtime_cap": 30, "overtime_warn": 20}')#>'{readings,norm,options,A}';
  assert not (a->>'fits')::boolean and (a->>'covered')::numeric = 60 and (a#>>'{lost,units}')::numeric > 0 and (a->>'cost')::numeric = 1188.00, 'no cabe: ' || a::text;
end $$;
reset role;
update erp.payroll_hours h set extra_hours = 5 where h.company_id = public.e('S') and h.period in ('2027-01-31', '2027-02-28') and h.employee_id in (select employee_id from erp.workforce_people);
set role authenticated;
do $$ declare a jsonb; begin
  -- el aviso desde 70, sin llegar a 80: con 10 hechas, el aviso a 25 salta con 19 más
  a := erp.capacity_options(public.e('S'), '2027-03-15', '{"overtime_warn": 25}')#>'{readings,norm,options,A}';
  assert (select bool_and(x->>'warning' = 'near') from jsonb_array_elements(a->'people') x), a::text;
  -- el último día: 24 − 12 de descanso − 8 = 4 horas por persona
  a := erp.capacity_options(public.e('S'), '2027-03-31')#>'{readings,norm,options,A}';
  assert not (a->>'fits')::boolean and (select bool_and((x->>'room')::numeric = 4) from jsonb_array_elements(a->'people') x), a::text;
end $$;

\echo '5. El plus de productividad'
do $$ declare b jsonb; begin
  b := erp.productivity_bonus(public.e('S'), '2027-03-01');
  assert (b->>'units')::numeric = 1330 and (b->>'hours')::numeric = 410 and (b->>'norm_units')::numeric = 1281.25 and (b->>'over')::numeric = 48.75, b::text;
  assert (b->>'amount')::numeric = 24.38 and (b->>'with_ss')::numeric = 32.18, b::text;
  assert (select sum((x->>'amount')::numeric) from jsonb_array_elements(b->'people') x) = 24.38 and jsonb_array_length(b->'people') = 6, 'repartido por horas, sin perder un céntimo';
  assert (erp.productivity_bonus(public.e('S'), '2027-02-01')->>'amount')::numeric = 0, 'sin partes no hay plus';
end $$;
reset role;
do $$ begin assert (select count(*) from erp.journal_entries) = (select n from public.num where k = 'asientos'), 'ni preparar, ni medir, ni comparar crean asientos'; end $$;
set role authenticated;
do $$ declare c jsonb; f jsonb; x jsonb; r record; v_emp uuid; v_plus numeric; begin
  select id into v_emp from erp.employees where company_id = public.e('S') and name = 'Jorge';
  v_plus := erp.employee_productivity_bonus(v_emp, '2027-03-31');
  assert v_plus between 4.06 and 4.07, v_plus::text;
  c := erp.payslip_calc(v_emp, '2027-03-31');
  -- sin el plus, la misma nómina
  perform erp.save_capacity_settings(jsonb_build_object('company_id', public.e('S'), 'bonus_per_unit', 0));
  f := erp.payslip_calc(v_emp, '2027-03-31');
  assert not exists (select 1 from jsonb_array_elements(f->'lines') y where y->>'concept' = 'productivity_bonus'), 'con el plus a cero no hay línea';
  perform erp.save_capacity_settings(jsonb_build_object('company_id', public.e('S'), 'bonus_per_unit', 0.50));
  assert (c->>'cc_base')::numeric - (f->>'cc_base')::numeric = v_plus and (c->>'cp_base')::numeric - (f->>'cp_base')::numeric = v_plus, 'cotiza por contingencias comunes y profesionales';
  assert (c->>'irpf_base')::numeric - (f->>'irpf_base')::numeric = v_plus and (c->>'irpf')::numeric > (f->>'irpf')::numeric and (c->>'ss_employer')::numeric > (f->>'ss_employer')::numeric, 'y lleva retención';
  select * into r from erp.run_payroll(jsonb_build_object('company_id', public.e('S'), 'period', '2027-03-31'));
  assert (select sum(l.amount) from erp.payslip_lines l where l.run_id = r.run_id and l.concept = 'productivity_bonus') = 24.38 and (select count(*) from erp.payslip_lines l where l.run_id = r.run_id and l.concept = 'productivity_bonus') = 6, 'en la nómina de marzo, seis líneas que suman 24,38';
end $$;
reset role;
do $$ begin assert (select count(*) from erp.journal_entries) > (select n from public.num where k = 'asientos'), 'el plus llega al diario con la nómina, y solo con ella'; end $$;
set role authenticated;

\echo '6. La asesoría'
do $$ declare b jsonb; p jsonb; o jsonb; begin
  assert (erp.capacity_balance(public.e('M'), '2026-02-01')#>>'{total,norm,missing}')::numeric = 0, 'febrero empezaba con gente de sobra';
  b := erp.capacity_balance(public.e('M'), '2026-02-15');
  assert b->>'engine' = 'services' and b->>'unit' = 'billable_hour' and b#>>'{absent,0,name}' = 'Júnior 3 (ficticio)', b::text;
  p := (select x from jsonb_array_elements(b->'posts') x where x->>'post' = 'JUNIOR');
  -- 139 horas facturables por hacer ÷ 0,75 = 185,33 de trabajo; dos personas × 8 × 10 = 160
  assert (p->>'left')::numeric = 139 and (p->>'capacity')::numeric = 160 and (p#>>'{norm,hours}')::numeric = 185.33 and (p#>>'{norm,missing}')::numeric = 25.33, p::text;
  assert (p#>>'{real,done}')::numeric = 141 and (p#>>'{real,hours}')::numeric = 236.60 and (p#>>'{real,missing}')::numeric = 76.60, 'al ritmo real faltan más: ' || p::text;
  -- la misma ficha: 139 − 160 × 0,75 = 19 horas facturables que se dejan de facturar, a la tarifa de un júnior
  o := erp.capacity_options(public.e('M'), '2026-02-15')#>'{readings,norm,options}';
  assert (o#>>'{C,lost,units}')::numeric = 19 and (o#>>'{C,lost,amount}')::numeric = 760 and (o#>>'{A,hours}')::numeric = 26 and jsonb_array_length(o#>'{A,people}') = 2, o::text;
  -- solo se comparan los puestos entre sí cuando pueden: al sénior le sobran horas y no tapan las del júnior
  assert (select (x#>>'{norm,spare}')::numeric from jsonb_array_elements(b->'posts') x where x->>'post' = 'SENIOR') = 94 and (b#>>'{total,norm,missing}')::numeric = 25.33, b->>'posts';
end $$;

\echo '7. El concurso del caso'
do $$ declare v numeric; begin
  -- patrimonio a 31-12-2026: los grupos 1 (10, 11, 12) después del cierre, con el resultado ya en la 129
  select -sum(l.debit - l.credit) into v from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = public.e('S') and j.status = 'posted' and j.posting_date <= '2026-12-31' and left(g.account_no, 2) in ('10', '11', '12') and j.id <> (select closing_entry_id from erp.year_closings y where y.company_id = public.e('S') and y.year = 2026);
  assert v = 96805.60, 'patrimonio de 2026, positivo: 96.805,60 y sale ' || v;
  assert (select amount from erp.receivable_impairments i where i.company_id = public.e('S') and i.id = (select impairment_ids[1] from erp.subsequent_events where company_id = public.e('S') and kind = 'adjusts')) = 7490.00, 'el cliente en concurso: 7.490,00';
end $$;

\echo '9. Los tipos provisionales'
do $$ declare c jsonb; v uuid; begin
  select id into v from erp.employees where company_id = public.e('S') and name = 'Marta';
  c := erp.payslip_calc(v, '2027-03-31');
  assert c->'warnings' @> '[{"code": "provisional_rates", "year": 2026}]'::jsonb, 'avisa: ' || (c->>'warnings');
  assert erp.payroll_rates_year(public.e('S'), 2026, 'ss') = 2026 and erp.payroll_rates_year(public.e('S'), 2027, 'ss') = 2026 and erp.payroll_rates_year(public.e('S'), 2028, 'ss') = 2028, 'solo si el convenio de ese año lo dice';
  assert not (erp.payslip_calc((select id from erp.employees where company_id = public.e('S') and name = 'Marta'), '2026-11-30')->'warnings' @> '[{"code": "provisional_rates"}]'::jsonb), '2026, con los suyos';
end $$;

\echo '10. Errores'
do $$ declare s uuid := public.e('S'); m uuid := public.per('Marta'); p jsonb; begin
  p := jsonb_build_object('company_id', s, 'employee_id', (select id from erp.employees where company_id = s and name = 'Pedro'), 'post', 'Operario de producción', 'hour_wage', 12);
  assert public.falla(format('select erp.save_workforce_person(%L)', p - 'employee_id'), 'Choose the person');
  assert public.falla(format('select erp.save_workforce_person(%L)', p || jsonb_build_object('employee_id', (select id from erp.service_staff where company_id = public.e('M') limit 1))), 'Choose the person');
  assert public.falla(format('select erp.save_workforce_person(%L)', p || '{"post": " "}'), 'Write the post');
  assert public.falla(format('select erp.save_workforce_person(%L)', p || '{"hours_day": 13}'), 'Check the hours');
  assert public.falla(format('select erp.save_workforce_person(%L)', p || '{"start_date": "2027-02-01", "end_date": "2027-01-01"}'), 'before the start');
  p := jsonb_build_object('company_id', s, 'person_id', m, 'from', '2027-03-20', 'reason', 'holiday');
  assert public.falla(format('select erp.save_availability(%L)', p || '{"reason": "gripe"}'), 'Choose the reason'), 'el motivo es una lista: nunca un diagnóstico';
  assert public.falla(format('select erp.save_availability(%L)', p || '{"to": "2027-03-01"}'), 'before the start');
  assert public.falla(format('select erp.save_availability(%L)', p || '{"to": "2029-03-01"}'), 'longer than a year');
  assert public.falla(format('select erp.save_availability(%L)', p || '{"reason": ""}'), 'no absence');
  p := jsonb_build_object('company_id', s, 'post', 'Operario de producción', 'units_per_hour', 3);
  assert public.falla(format('select erp.save_productivity_norm(%L)', p || '{"units_per_hour": 0}'), 'greater than zero');
  assert public.falla(format('select erp.save_productivity_norm(%L)', p || jsonb_build_object('product_id', gen_random_uuid())), 'not of this company');
  -- el máximo legal no se puede subir, ni el recargo bajar de la hora ordinaria
  assert public.falla(format('select erp.save_capacity_settings(%L)', jsonb_build_object('company_id', s, 'overtime_cap', 90)), 'out of range: overtime_cap'), 'nunca más de 80';
  assert public.falla(format('select erp.capacity_options(%L, %L, %L)', s, '2027-03-15', '{"overtime_cap": 90}'), 'out of range'), 'ni probando';
  assert public.falla(format('select erp.save_capacity_settings(%L)', jsonb_build_object('company_id', s, 'overtime_pct', 90)), 'out of range: overtime_pct'), 'ni menos que la ordinaria';
end $$;
-- unas vacaciones de Marta, y su vuelta
begin;
do $$ declare s uuid := public.e('S'); begin
  assert (erp.save_availability(jsonb_build_object('company_id', s, 'person_id', public.per('Marta'), 'from', '2027-03-22', 'to', '2027-03-24', 'reason', 'holiday'))->>'days')::int = 3;
  assert (erp.capacity_balance(s, '2027-03-15')#>>'{total,capacity}')::numeric = 416 and (erp.capacity_balance(s, '2027-03-01')#>>'{total,capacity}')::numeric = 936, 'unas vacaciones se saben desde el día 1';
  perform erp.save_availability(jsonb_build_object('company_id', s, 'person_id', public.per('Marta'), 'from', '2027-03-22', 'to', '2027-03-24'));
  assert (erp.capacity_balance(s, '2027-03-15')#>>'{total,capacity}')::numeric = 440, 'y al quitarlas, 440';
  -- sin norma no se inventa
  perform erp.delete_productivity_norm(n.id) from erp.productivity_norms n where n.company_id = s;
  assert not (erp.capacity_balance(s, '2027-03-15')->>'ready')::boolean and erp.capacity_balance(s, '2027-03-15')->>'missing' = 'norms', erp.capacity_balance(s, '2027-03-15')::text;
end $$;
rollback;

\echo '11. RLS y borrado'
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$ declare s uuid := public.e('S'); q text; begin
  assert (select count(*) from erp.workforce_people) = 0 and (select count(*) from erp.workforce_availability) = 0 and (select count(*) from erp.productivity_norms) = 0 and (select count(*) from erp.capacity_settings) = 0, 'otro usuario no ve nada';
  foreach q in array array['capacity_balance(%L)', 'capacity_options(%L)', 'productivity_bonus(%L, ''2027-03-01'')', 'capacity_setup(%L)'] loop
    assert public.falla(format('select erp.' || q, s), 'not found (or no permission)'), q;
  end loop;
  foreach q in array array['save_workforce_person', 'save_availability', 'save_productivity_norm', 'save_capacity_settings'] loop
    assert public.falla(format('select erp.%I(%L)', q, jsonb_build_object('company_id', s)), 'No permission'), q;
  end loop;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset
do $$ begin
  assert public.falla('insert into erp.capacity_settings (company_id) values (gen_random_uuid())', 'permission denied'), 'ni el dueño escribe a mano en las tablas';
  assert public.falla('delete from erp.workforce_availability', 'permission denied');
end $$;
reset role;
do $$ declare t text; begin
  foreach t in array array['workforce_people', 'workforce_availability', 'productivity_norms', 'capacity_settings'] loop
    assert (select relrowsecurity from pg_class where oid = ('erp.' || t)::regclass) and not has_table_privilege('anon', 'erp.' || t, 'select'), t;
  end loop;
  foreach t in array array['capacity_balance(uuid, date)', 'capacity_options(uuid, date, jsonb)', 'productivity_bonus(uuid, date, date)', 'capacity_setup(uuid, date)'] loop
    assert not has_function_privilege('anon', 'erp.' || t, 'execute') and has_function_privilege('authenticated', 'erp.' || t, 'execute'), t;
  end loop;
end $$;
set role authenticated;
do $$ begin
  perform erp.delete_company(public.e('S'));
  assert not exists (select 1 from erp.workforce_people where company_id = public.e('S')) and not exists (select 1 from erp.companies where id = public.e('S')), 'la empresa se borra entera';
end $$;
reset role;
\echo 'FASE 123 OK'
