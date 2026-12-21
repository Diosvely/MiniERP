-- =====================================================================
-- erp.record_shrinkage · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0131_retail_case   →   la vigente es la de 0131_retail_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.record_shrinkage(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date    date := nullif(btrim(p->>'date'), '')::date;
  v_amount  numeric := round(nullif(btrim(p->>'amount'), '')::numeric, 2);
  v_reason  text := coalesce(nullif(btrim(p->>'reason'), ''), 'other');
  f erp.goods_families; v_last erp.goods_counts; v_fy erp.fiscal_years; v_id uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  f := erp.goods_family(v_company, p->>'family');
  if f.id is null then raise exception 'Unknown family: %', p->>'family'; end if;
  if v_date is null then raise exception 'Choose the date of the shrinkage'; end if;
  if v_amount is null or v_amount <= 0 then raise exception 'The shrinkage (at cost) must be greater than zero'; end if;
  if v_reason not in ('expired', 'breakage', 'breakdown', 'other') then raise exception 'Invalid reason: %', v_reason; end if;
  select * into v_fy from erp.fiscal_years where company_id = v_company and v_date between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %', v_date; end if;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', v_fy.year; end if;
  v_last := erp.goods_last_count(v_company);
  if v_last.id is not null and (v_last.year, v_last.month) >= (extract(year from v_date)::int, extract(month from v_date)::int) then
    raise exception 'The month %/% is already counted: undo the count first', lpad(extract(month from v_date)::text, 2, '0'), extract(year from v_date);
  end if;
  insert into erp.goods_shrinkage (company_id, family_id, shrink_date, amount, reason, note)
  values (v_company, f.id, v_date, v_amount, v_reason, nullif(btrim(p->>'note'), '')) returning id into v_id;
  return jsonb_build_object('id', v_id, 'family', f.code, 'amount', v_amount);
end $function$
;
