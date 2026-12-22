-- =====================================================================
-- erp.budget_engine_hotel · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0136_budget_engines   →   la vigente es la de 0136_budget_engines
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_engine_hotel(p_model uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare b erp.budget_models; h jsonb; m int; v_rooms numeric; v_days int; v_nights numeric; v_room numeric; v_fb numeric; v_rate numeric; v_credit numeric; v_dep numeric; v_dep0 numeric; v_food numeric;
begin
  select * into b from erp.budget_models where id = p_model; h := b.assumptions;
  select -coalesce(sum(amount), 0) into v_dep0 from erp.budget_opening(b.company_id, b.year) where item = 'deposits';
  for m in 1..12 loop
    v_rooms := coalesce((h->>'rooms')::numeric, (select f.rooms from erp.business_facts f where f.company_id = b.company_id and f.rooms > 0
                 and (f.year, f.month) <= (b.year, m) order by f.year desc, f.month desc limit 1),
                 (select f.rooms from erp.business_facts f where f.company_id = b.company_id and f.rooms > 0 order by f.year, f.month limit 1));
    v_days := extract(day from make_date(b.year, m, 1) + interval '1 month' - interval '1 day')::int;
    v_nights := round(v_rooms * v_days * erp.budget_at(h->'occupancy', m) / 100, 0);
    v_room := round(v_nights * erp.budget_at(h->'adr', m), 2); v_fb := round(v_nights * erp.budget_at(h->'fb', m), 2);
    v_rate := erp.budget_at(h->'tax', m); v_credit := erp.budget_at(h->'credit_share', m); v_dep := erp.budget_at(h->'deposits', m);
    v_food := round(v_fb * erp.budget_at(h->'fb_cost', m) / 100, 2);
    insert into erp.budget_model_lines (model_id, company_id, month, section, concept, sort, amount, tax, flow, party, item, cash_date, cash_concept)
    select b.id, b.company_id, m, q.sec, q.con, q.s, q.v, round(q.v * q.r / 100, 2), q.fl, q.pa, q.it, erp.budget_due(b.year, m, q.d, q.n), q.cc
    from (select x.con, x.s, x.v, round(x.v * v_credit / 100, 2) as cr from (values ('rooms', 1, v_room), ('food_beverage', 2, v_fb)) x(con, s, v)) z
    cross join lateral (values
      ('income', z.con, z.s, z.cr,       v_rate, 'collection', 'customers', null::text, 31, coalesce((h->>'credit_days')::int, 60), 'sales'),
      ('income', z.con, z.s, z.v - z.cr, v_rate, 'collection', 'customers', null,       15, 0, 'sales')) q(sec, con, s, v, r, fl, pa, it, d, n, cc)
    where q.v <> 0
    union all
    select b.id, b.company_id, m, q.sec, q.con, q.s, q.v, round(q.v * q.r / 100, 2), q.fl, q.pa, q.it, erp.budget_due(b.year, m, q.d, q.n), q.cc
    from (values
      ('variable', 'food_cost',  1, v_food, erp.budget_at(h->'food_tax', m), 'payment', 'suppliers', null, coalesce((h->>'food_day')::int, 15), coalesce((h->>'food_days')::int, 30), 'purchases_other'),
      ('variable', 'commission', 2, round(v_room * erp.budget_at(h->'commission', m) / 100, 2), v_rate, 'payment', 'creditors', null, 31, 0, 'services'),
      ('variable', 'amenities',  3, round(v_nights * erp.budget_at(h->'amenities', m), 2), v_rate, 'payment', 'creditors', null, 31, 0, 'services'),
      -- los depósitos: se descuentan los del mes anterior y entran los del siguiente
      ('balance',  'deposits',   1, -v_dep0, v_rate, 'collection', 'customers', 'deposits', 15, 0, 'sales'),
      ('balance',  'deposits',   2, v_dep,   v_rate, 'collection', 'customers', 'deposits', 15, 0, 'sales')) q(sec, con, s, v, r, fl, pa, it, d, n, cc)
    where q.v <> 0;
    v_dep0 := v_dep;
  end loop;
end $function$
;
