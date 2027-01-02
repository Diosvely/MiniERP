-- =====================================================================
-- erp.stock_kardex_balance · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0166_warehouse_credits   →   la vigente es la de 0166_warehouse_credits
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_kardex_balance(p_company uuid, p_to date)
 RETURNS TABLE(acc uuid, book numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_cut date;
begin
  if p_company is null or not erp.can_read(p_company) or not exists (select 1 from erp.stock_settings s where s.company_id = p_company and s.start_date <= p_to) then return; end if;
  select greatest((select max((make_date(m.year, m.month, 1) + interval '1 month' - interval '1 day')::date) from erp.stock_months m
                   where m.company_id = p_company and m.status = 'closed' and (make_date(m.year, m.month, 1) + interval '1 month' - interval '1 day')::date <= p_to),
                  (select max(make_date(c.year, 1, 1)) from erp.stock_method_changes c where c.company_id = p_company and make_date(c.year, 1, 1) <= p_to)) into v_cut;
  return query
    select (select g.id from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting' and g.account_no like ma.stock_account || '%'
            order by g.account_no limit 1) as acc2, sum(coalesce(k.balance_value, 0))
    from erp.materials ma
    left join lateral (select v.balance_value from erp.stock_valuate(ma.id) with ordinality v
                       where v.move_date < v_cut or (v.move_date = v_cut and (v.kind = 'method_change' or extract(day from v_cut) > 1))
                       order by v.ordinality desc limit 1) k on true
    where ma.company_id = p_company and exists (select 1 from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting' and g.account_no like ma.stock_account || '%')
    group by 1;
end $function$
;
