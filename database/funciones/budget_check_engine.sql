-- =====================================================================
-- erp.budget_check_engine · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0136_budget_engines   →   la vigente es la de 0136_budget_engines
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_check_engine(p_company uuid, p_year integer, p_engine text, h jsonb)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_template text; v_expected text;
begin
  if p_engine is null or p_engine not in ('factory', 'retail', 'online', 'hotel', 'services', 'construction') then
    raise exception 'Unknown budget engine: %', coalesce(p_engine, '—'); end if;
  if p_engine = 'factory' then
    if not exists (select 1 from erp.budgets where company_id = p_company and year = p_year) then
      raise exception 'The factory engine needs the % budget by boxes: create it first', p_year; end if;
    return;
  end if;
  select template into v_template from erp.business_facts where company_id = p_company order by year desc, month desc limit 1;
  v_expected := case v_template when 'advisory' then 'services' else v_template end;
  if v_expected is not null and v_expected <> p_engine then
    raise exception 'The % engine does not match this company: its sector is %', p_engine, v_expected; end if;
  if p_engine = 'retail' and jsonb_array_length(coalesce(h->'families', '[]')) = 0 then raise exception 'The retail engine needs at least one family'; end if;
  if p_engine = 'online' and jsonb_array_length(coalesce(h->'channels', '[]')) = 0 then raise exception 'The online engine needs at least one channel'; end if;
  if p_engine = 'hotel' and h->>'rooms' is null and not exists (select 1 from erp.business_facts where company_id = p_company and rooms > 0) then
    raise exception 'The hotel engine needs the number of rooms'; end if;
end $function$
;
