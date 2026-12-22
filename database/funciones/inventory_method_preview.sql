-- =====================================================================
-- erp.inventory_method_preview · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0137_errors_estimates_related   →   la vigente es la de 0137_errors_estimates_related
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.inventory_method_preview(p_company uuid, p_date date, p_method text, p_tax_rate numeric DEFAULT 25)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_from text; v_mats jsonb; v_g numeric; v_tax numeric; v_net numeric;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Warehouse not found (or no permission)'; end if;
  if p_method is null or p_method not in ('average', 'fifo') then raise exception 'Valuation method: weighted average or FIFO (LIFO is not allowed, NRV 10)'; end if;
  if p_date is null or p_date <> date_trunc('year', p_date)::date then raise exception 'A change of method starts on 1 January'; end if;
  if not exists (select 1 from erp.stock_settings where company_id = p_company and start_date < p_date) then
    raise exception 'There is no warehouse with moves before %', p_date;
  end if;
  v_from := erp.stock_method(p_company, extract(year from p_date)::int);
  if exists (select 1 from erp.stock_method_changes c where c.company_id = p_company and c.year >= extract(year from p_date)::int) then
    raise exception 'The method of the warehouse was already changed from %', p_date;
  end if;
  if v_from = p_method then raise exception 'The warehouse already uses that method'; end if;
  if exists (select 1 from erp.stock_moves where company_id = p_company and move_date >= p_date) then
    raise exception 'There are warehouse moves from %: change the method before the first one', p_date;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('code', m.code, 'name', m.name, 'name_en', m.name_en, 'unit', m.unit, 'stock_account', m.stock_account,
           'qty', o.balance_qty, 'old_value', o.balance_value, 'new_value', n.balance_value, 'difference', n.balance_value - o.balance_value) order by m.sort, m.code), '[]'),
         coalesce(sum(n.balance_value - o.balance_value), 0)
    into v_mats, v_g
  from erp.materials m
  cross join lateral (select x.balance_qty, x.balance_value from erp.stock_valuate(m.id) with ordinality x where x.move_date < p_date order by x.ordinality desc limit 1) o
  cross join lateral (select x.balance_value from erp.stock_valuate(m.id, p_method) with ordinality x where x.move_date < p_date order by x.ordinality desc limit 1) n
  where m.company_id = p_company;
  select e.tax, e.net into v_tax, v_net from erp.prior_tax_effect(v_g, p_tax_rate) e;
  return jsonb_build_object('from', v_from, 'to', p_method, 'date', p_date, 'materials', v_mats, 'gross', v_g, 'tax_rate', p_tax_rate, 'tax', v_tax, 'net', v_net);
end $function$
;
