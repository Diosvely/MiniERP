-- =====================================================================
-- erp.forecast_zoom · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0125_management_forecast 0158_operation_date   →   la vigente es la de 0158_operation_date
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.forecast_zoom(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid; v_cut date := (p->>'cutoff_date')::date; v_section text := p->>'section';
  v_kind text := p->>'kind'; v_product text := nullif(p->>'product', ''); v_start date; v_end date; f jsonb; r jsonb := '[]';
begin
  if v_company is null or not erp.can_report(v_company) then raise exception 'Company not found (or no permission)'; end if;
  if v_cut is null then raise exception 'The cut-off date is required'; end if;
  v_start := date_trunc('month', v_cut)::date; v_end := (v_start + interval '1 month - 1 day')::date;
  f := erp.forecast_month(v_company, v_cut);
  if v_section in ('sales', 'variable') and v_kind = 'actual' then
    select coalesce(jsonb_agg(jsonb_build_object('type', 'invoice', 'date', i.invoice_date, 'document', i.invoice_no,
             'partner', bp.name, 'product', cp.code, 'boxes', il.quantity, 'amount', il.amount, 'description', il.description)
             order by i.invoice_date, i.invoice_no, il.line_no), '[]')
    into r
    from erp.invoice_lines il join erp.invoices i on i.id = il.invoice_id join erp.cost_products cp on cp.id = il.product_id
    left join erp.business_partners bp on bp.id = i.partner_id
    where il.company_id = v_company and i.invoice_type = 'sale' and coalesce(i.operation_date, i.invoice_date) between v_start and v_cut
      and (v_product is null or cp.code = v_product);
  elsif v_section in ('sales', 'variable') and v_kind = 'committed' then
    select coalesce(jsonb_agg(jsonb_build_object('type', 'order', 'date', o.delivery_date, 'document', o.order_no,
             'partner', bp.name, 'product', cp.code, 'boxes', o.boxes, 'price', o.price, 'amount', round(o.boxes * o.price, 2))
             order by o.delivery_date, o.order_no, cp.sort), '[]')
    into r
    from erp.customer_orders o join erp.cost_products cp on cp.id = o.product_id left join erp.business_partners bp on bp.id = o.partner_id
    where o.company_id = v_company and o.status = 'confirmed' and o.delivery_date > v_cut and o.delivery_date <= v_end
      and (v_product is null or cp.code = v_product);
  elsif v_section in ('sales', 'variable') and v_kind = 'estimated' then
    select coalesce(jsonb_agg(jsonb_build_object('type', 'pace', 'product', x->>'product', 'name', x->>'name',
             'actual_boxes', (x->>'actual_boxes')::numeric, 'elapsed', (f#>>'{days,elapsed}')::int, 'left', (f#>>'{days,left}')::int,
             'pace_boxes', (x->>'pace_boxes')::numeric, 'committed_boxes', (x->>'committed_boxes')::numeric,
             'estimated_boxes', (x->>'estimated_boxes')::numeric, 'price', (x->>'estimated_price')::numeric,
             'variable_cost', (x->>'variable_cost')::numeric, 'amount', (x->>'estimated_sales')::numeric)), '[]')
    into r from jsonb_array_elements(f->'products') x where v_product is null or x->>'product' = v_product;
  elsif v_section = 'fixed' then
    r := jsonb_build_object('payroll', f->'payroll',
      'assets', (select coalesce(jsonb_agg(jsonb_build_object('code', d.code, 'name', d.name, 'account', d.account, 'amount', d.amount)), '[]')
                 from erp.forecast_depreciation(v_company, v_start) d),
      'contracts', (select coalesce(jsonb_agg(jsonb_build_object('concept', c.concept, 'concept_en', c.concept_en, 'account', c.account,
                      'amount', c.amount, 'start_date', c.start_date) order by c.account), '[]')
                    from erp.fixed_contracts c where c.company_id = v_company and c.start_date <= v_end and (c.end_date is null or c.end_date >= v_start)),
      'days', f->'days');
  elsif v_section = 'extraordinary' then
    select coalesce(jsonb_agg(l), '[]') into r from jsonb_array_elements(f->'lines') l where l->>'section' = 'extraordinary';
  elsif v_section = 'selling_variable' then
    select coalesce(jsonb_agg(l), '[]') into r from jsonb_array_elements(f->'lines') l where l->>'section' = 'selling_variable';
  else
    raise exception 'Unknown forecast amount: % %', v_section, v_kind;
  end if;
  return jsonb_build_object('section', v_section, 'kind', v_kind, 'product', v_product, 'items', r);
end $function$
;
