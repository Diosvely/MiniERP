-- =====================================================================
-- erp.save_production_report · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_production_report(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_date date := nullif(p->>'date', '')::date; x jsonb; y jsonb; v_mat jsonb; v_warn text[] := '{}'; n int := 0; v_day date; v_y int; v_m int;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_date is null then raise exception 'Choose the day'; end if;
  if jsonb_array_length(coalesce(p->'products', '[]')) = 0 then raise exception 'The report needs at least one product'; end if;
  v_y := extract(year from v_date); v_m := extract(month from v_date);
  if exists (select 1 from erp.calendar_days(v_company, v_date, v_date) c where c.weight = 0) then v_warn := array_append(v_warn, 'non_working_day'); end if;
  delete from erp.production_reports where company_id = v_company and report_date = v_date;
  delete from erp.daily_costs where company_id = v_company and cost_date = v_date;
  for x in select * from jsonb_array_elements(p->'products') loop
    if not exists (select 1 from erp.cost_products c where c.id = (x->>'product_id')::uuid and c.company_id = v_company) then raise exception 'This product is not of this company'; end if;
    if coalesce((x->>'boxes')::numeric, 0) < 0 or coalesce((x->>'hours')::numeric, 0) < 0 or coalesce((x->>'hour_cost')::numeric, 0) < 0 or coalesce((x->>'sale_price')::numeric, 0) < 0 then
      raise exception 'The figures of the report cannot be negative'; end if;
    v_mat := '[]';
    for y in select * from jsonb_array_elements(coalesce(x->'materials', '[]')) loop
      if coalesce(btrim(y->>'concept'), '') = '' or coalesce((y->>'kg')::numeric, 0) < 0 or coalesce((y->>'price')::numeric, 0) < 0 then raise exception 'The figures of the report cannot be negative'; end if;
      v_mat := v_mat || jsonb_build_object('concept', btrim(y->>'concept'), 'kg', round(coalesce((y->>'kg')::numeric, 0), 3), 'price', round(coalesce((y->>'price')::numeric, 0), 4));
      if not exists (select 1 from erp.flash_factory_plan(v_company, v_y, v_m) f where f.kind = 'material' and f.concept = btrim(y->>'concept')) then v_warn := array_append(v_warn, 'not_in_plan'); end if;
    end loop;
    if not exists (select 1 from erp.flash_factory_plan(v_company, v_y, v_m) f where f.kind = 'product' and f.product_id = (x->>'product_id')::uuid) then v_warn := array_append(v_warn, 'not_in_plan'); end if;
    insert into erp.production_reports (company_id, report_date, product_id, boxes, hours, hour_cost, sale_price, materials)
    values (v_company, v_date, (x->>'product_id')::uuid, coalesce((x->>'boxes')::numeric, 0), coalesce((x->>'hours')::numeric, 0), coalesce((x->>'hour_cost')::numeric, 0), (x->>'sale_price')::numeric, v_mat);
    n := n + 1;
  end loop;
  for x in select * from jsonb_array_elements(coalesce(p->'costs', '[]')) loop
    v_day := coalesce(nullif(x->>'date', '')::date, v_date);
    if coalesce(btrim(x->>'concept'), '') = '' then raise exception 'Every cost of the report needs its concept'; end if;
    if coalesce((x->>'amount')::numeric, 0) < 0 then raise exception 'The figures of the report cannot be negative'; end if;
    if v_day < v_date then raise exception 'A committed cost has a later date than the report'; end if;
    if coalesce((x->>'amount')::numeric, 0) = 0 then delete from erp.daily_costs where company_id = v_company and cost_date = v_day and concept = btrim(x->>'concept');
    else insert into erp.daily_costs (company_id, cost_date, concept, amount) values (v_company, v_day, btrim(x->>'concept'), round((x->>'amount')::numeric, 2))
         on conflict (company_id, cost_date, concept) do update set amount = excluded.amount; end if;
    if not exists (select 1 from erp.flash_factory_plan(v_company, v_y, v_m) f where f.kind in ('variable', 'fixed') and f.concept = btrim(x->>'concept')) then v_warn := array_append(v_warn, 'not_in_plan'); end if;
  end loop;
  return jsonb_build_object('date', v_date, 'products', n, 'warnings', (select coalesce(jsonb_agg(distinct w), '[]') from unnest(v_warn) w));
end $function$
;
