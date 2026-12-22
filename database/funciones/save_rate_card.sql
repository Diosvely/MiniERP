-- =====================================================================
-- erp.save_rate_card · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_rate_card(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid; v_code text := upper(btrim(p->>'code')); v_name text := nullif(btrim(p->>'name'), '');
  v_from date := nullif(btrim(p->>'valid_from'), '')::date; v_cost numeric := nullif(btrim(p->>'monthly_cost'), '')::numeric;
  v_hours numeric := coalesce(nullif(btrim(p->>'monthly_hours'), '')::numeric, 160); v_rate numeric := nullif(btrim(p->>'standard_rate'), '')::numeric; v erp.rate_cards;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_code is null or v_code !~ '^[0-9A-Z]{1,8}$' then raise exception 'Grade code: up to 8 letters or digits'; end if;
  if v_name is null then raise exception 'Name the grade'; end if;
  if v_from is null then raise exception 'Write the date from which the rate applies'; end if;
  if v_cost is null or v_cost < 0 then raise exception 'Write the monthly cost of one person'; end if;
  if v_hours <= 0 or v_hours > 744 then raise exception 'The hours of a month go from 1 to 744'; end if;
  if v_rate is null or v_rate <= 0 then raise exception 'The standard rate must be greater than zero'; end if;
  insert into erp.rate_cards (company_id, code, name, name_en, valid_from, monthly_cost, monthly_hours, standard_rate, sort)
  values (v_company, v_code, v_name, nullif(btrim(p->>'name_en'), ''), v_from, v_cost, v_hours, v_rate, coalesce(nullif(p->>'sort', '')::int, 0))
  on conflict (company_id, code, valid_from) do update set name = excluded.name, name_en = excluded.name_en, monthly_cost = excluded.monthly_cost,
    monthly_hours = excluded.monthly_hours, standard_rate = excluded.standard_rate, sort = excluded.sort
  returning * into v;
  return jsonb_build_object('id', v.id, 'code', v.code, 'standard_rate', v.standard_rate);
end $function$
;
