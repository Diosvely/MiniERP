-- =====================================================================
-- erp.inventory_method_change · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0137_errors_estimates_related   →   la vigente es la de 0137_errors_estimates_related
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.inventory_method_change(p_company uuid, p_date date, p_method text, p_reason text DEFAULT NULL::text, p_tax_rate numeric DEFAULT 25)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v jsonb; v_lines jsonb; v_id uuid; v_year int := extract(year from p_date)::int; m record;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  v := erp.inventory_method_preview(p_company, p_date, p_method, p_tax_rate);
  select coalesce(jsonb_agg(jsonb_build_object('account_id', (select g.id from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting'
                                                              and g.account_no like x.acc || '%' order by g.account_no limit 1), 'amount', x.amt)), '[]')
    into v_lines
  from (select e->>'stock_account' as acc, sum((e->>'difference')::numeric) as amt from jsonb_array_elements(v->'materials') e group by 1
        having sum((e->>'difference')::numeric) <> 0) x;
  if exists (select 1 from jsonb_array_elements(v_lines) x where x->>'account_id' is null) then
    raise exception 'Close the warehouse of the previous year first: its stock is not in the books yet';
  end if;
  v_id := erp.prior_adjust_core(jsonb_build_object('company_id', p_company, 'kind', 'policy', 'affected_year', v_year - 1, 'date', p_date,
    'description', coalesce(nullif(btrim(p_reason), ''), 'Existencias · de ' || case v->>'from' when 'fifo' then 'FIFO' else 'precio medio' end
                            || ' a ' || case p_method when 'fifo' then 'FIFO' else 'precio medio' end),
    'tax_rate', p_tax_rate, 'details', v), v_lines);
  insert into erp.stock_methods (company_id, year, method) values (p_company, v_year, p_method)
  on conflict (company_id, year) do update set method = excluded.method;
  insert into erp.stock_method_changes (company_id, year, method, adjustment_id) values (p_company, v_year, p_method, v_id);
  for m in select id from erp.materials where company_id = p_company loop perform erp.stock_revalue(m.id); end loop;
  return erp.prior_adjust_json(v_id);
end $function$
;
