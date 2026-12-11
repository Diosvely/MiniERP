-- =====================================================================
-- erp.cost_month_calc · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0111_process_costing 0112_process_costing_wip   →   la vigente es la de 0112_process_costing_wip
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cost_month_calc(p_month uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  m erp.cost_months; v_from date; v_to date; v_prev uuid; v_ready boolean;
  v_steps jsonb; v_products jsonb; v_scrap jsonb; v_wip jsonb; v_wh jsonb; v_balance jsonb; v_outside numeric; v_out jsonb;
  v_mat numeric; v_conv numeric; v_over numeric; v_prod numeric; v_fin numeric;
  v_finished numeric; v_wip_close numeric; v_wip_open numeric; v_abn numeric;
begin
  select * into m from erp.cost_months where id = p_month;
  if not found or not erp.can_report(m.company_id) then raise exception 'Costing month not found (or no permission)'; end if;
  v_from := make_date(m.year, m.month, 1);
  v_to := (v_from + interval '1 month' - interval '1 day')::date;
  v_prev := erp.cost_prev_month(p_month);
  -- ¿Están cerradas todas las anteriores? (si no, la existencia inicial aún puede cambiar)
  v_ready := not exists (select 1 from erp.cost_months x where x.company_id = m.company_id and x.status = 'draft'
                         and (x.year, x.month) < (m.year, m.month));

  -- Fase a fase, por producto: lo recibido del centro anterior + lo añadido en el centro − lo que se queda en curso −
  -- la merma anormal = lo que pasa al siguiente
  with recursive
  fl as (
    select f.product_id, f.center_id, c.code as center, c.sort, c.kind, c.out_unit, c.base, c.normal_scrap_pct,
           f.qty_in, f.qty_out, f.qty_scrap, f.wip_qty, f.wip_pct,
           case when c.normal_scrap_pct is null then f.qty_scrap
                else least(f.qty_scrap, round(f.qty_in * c.normal_scrap_pct / 100, 3)) end as normal_scrap,
           case when c.normal_scrap_pct is null then 0
                else greatest(f.qty_scrap - round(f.qty_in * c.normal_scrap_pct / 100, 3), 0) end as abnormal_scrap,
           coalesce(a.materials, 0) as materials, coalesce(a.conversion, 0) as conversion,
           coalesce(w.qty, 0) as open_qty, coalesce(w.value_material, 0) as open_m, coalesce(w.value_conversion, 0) as open_c,
           row_number() over (partition by f.product_id order by c.sort, c.code) as step
    from erp.cost_flows f join erp.cost_centers c on c.id = f.center_id
    left join erp.cost_allocations(p_month) a on a.center_id = f.center_id and a.product_id = f.product_id
    left join erp.cost_wip w on w.month_id = v_prev and w.center_id = f.center_id and w.product_id = f.product_id
    where f.month_id = p_month),
  chain as (
    select fl.*, 0::numeric as received, s.*
    from fl cross join lateral erp.cost_step(0, fl.open_m, fl.open_c, fl.materials, fl.conversion, fl.qty_out, fl.wip_qty,
                                             fl.wip_pct, fl.abnormal_scrap) s
    where fl.step = 1
    union all
    select fl.*, ch.transferred, s.*
    from fl join chain ch on ch.product_id = fl.product_id and fl.step = ch.step + 1
    cross join lateral erp.cost_step(ch.transferred, fl.open_m, fl.open_c, fl.materials, fl.conversion, fl.qty_out, fl.wip_qty,
                                     fl.wip_pct, fl.abnormal_scrap) s)
  select jsonb_agg(jsonb_build_object('product', p.code, 'center', ch.center, 'step', ch.step, 'kind', ch.kind,
           'unit', ch.out_unit, 'base', ch.base, 'qty_in', ch.qty_in, 'qty_out', ch.qty_out, 'qty_scrap', ch.qty_scrap,
           'normal_scrap_pct', ch.normal_scrap_pct, 'normal_scrap', ch.normal_scrap, 'abnormal_scrap', ch.abnormal_scrap,
           'wip_qty', ch.wip_qty, 'wip_pct', ch.wip_pct, 'open_wip_qty', ch.open_qty, 'open_wip', ch.open_m + ch.open_c,
           'eq_mat', ch.eq_mat, 'eq_conv', ch.eq_conv, 'mat_unit', ch.mat_unit, 'conv_unit', ch.conv_unit,
           'received', ch.received, 'materials', ch.materials, 'conversion', ch.conversion,
           'added', ch.materials + ch.conversion, 'gross', ch.gross,
           'wip_material', ch.wip_mat, 'wip_conversion', ch.wip_conv, 'wip_value', ch.wip_mat + ch.wip_conv,
           'abnormal_cost', ch.abnormal_cost, 'accumulated', ch.transferred,
           'unit_cost', case when ch.qty_out > 0 then round(ch.transferred / ch.qty_out, 6) end)
           order by p.sort, p.code, ch.step) into v_steps
  from chain ch join erp.cost_products p on p.id = ch.product_id;

  -- Por producto: el coste de producción (lo que sale del último centro), las cajas y el coste por caja y por frasco
  select jsonb_agg(y.x order by y.sort, y.code) into v_products from (
    select p.sort, p.code, jsonb_build_object('product', p.code, 'name', p.name, 'name_en', p.name_en, 'jars_per_box', p.jars_per_box,
             'kg_per_jar', p.kg_per_jar, 'sale_price', p.sale_price,
             'cost', (s->>'accumulated')::numeric, 'boxes', (s->>'qty_out')::numeric,
             'per_box', case when (s->>'qty_out')::numeric > 0 then round((s->>'accumulated')::numeric / (s->>'qty_out')::numeric, 6) end,
             'per_jar', case when (s->>'qty_out')::numeric > 0 then round((s->>'accumulated')::numeric / (s->>'qty_out')::numeric / p.jars_per_box, 6) end,
             'sold', (select cs.boxes from erp.cost_sales cs where cs.month_id = p_month and cs.product_id = p.id)) as x
    from erp.cost_products p
    join lateral (select s from jsonb_array_elements(coalesce(v_steps, '[]')) s where s->>'product' = p.code
                  order by (s->>'step')::int desc limit 1) last on true
    where p.company_id = m.company_id) y;

  -- La merma: la normal (informativa: al coste por unidad que entra, la absorben las unidades buenas) y la anormal
  -- (a la PyG: al coste por unidad buena esperada del centro)
  select jsonb_agg(jsonb_build_object('product', s->>'product', 'center', s->>'center', 'qty', (s->>'qty_scrap')::numeric,
           'normal_pct', (s->>'normal_scrap_pct')::numeric, 'normal_qty', (s->>'normal_scrap')::numeric,
           'unit_cost', round(((s->>'materials')::numeric + (s->>'conversion')::numeric) / (s->>'qty_in')::numeric, 6),
           'cost', round((s->>'normal_scrap')::numeric * ((s->>'materials')::numeric + (s->>'conversion')::numeric) / (s->>'qty_in')::numeric, 2),
           'abnormal_qty', (s->>'abnormal_scrap')::numeric,
           'abnormal_unit_cost', case when (s->>'abnormal_scrap')::numeric > 0
                                      then round((s->>'abnormal_cost')::numeric / (s->>'abnormal_scrap')::numeric, 6) end,
           'abnormal_cost', (s->>'abnormal_cost')::numeric)
           order by t.o) into v_scrap
  from jsonb_array_elements(coalesce(v_steps, '[]')) with ordinality as t(s, o)
  where (s->>'qty_scrap')::numeric > 0 and (s->>'qty_in')::numeric > 0;

  -- La producción en curso: la final (del mes) y la inicial (del mes anterior cerrado)
  select jsonb_agg(jsonb_build_object('product', s->>'product', 'center', s->>'center', 'unit', s->>'unit',
           'qty', (s->>'wip_qty')::numeric, 'pct', (s->>'wip_pct')::numeric,
           'eq_conv', (s->>'wip_qty')::numeric * (s->>'wip_pct')::numeric / 100,
           'mat_unit', (s->>'mat_unit')::numeric, 'conv_unit', (s->>'conv_unit')::numeric,
           'value_material', (s->>'wip_material')::numeric, 'value_conversion', (s->>'wip_conversion')::numeric,
           'value', (s->>'wip_value')::numeric, 'open_qty', (s->>'open_wip_qty')::numeric, 'open_value', (s->>'open_wip')::numeric)
           order by t.o) into v_wip
  from jsonb_array_elements(coalesce(v_steps, '[]')) with ordinality as t(s, o)
  where (s->>'wip_qty')::numeric > 0 or (s->>'open_wip')::numeric <> 0;

  -- Totales de la analítica
  select coalesce(sum(i.amount) filter (where c.kind = 'production' and i.concept = 'material'), 0),
         coalesce(sum(i.amount) filter (where c.kind = 'production' and i.concept <> 'material'), 0),
         coalesce(sum(i.amount) filter (where c.kind = 'finished'), 0),
         coalesce(sum(i.amount) filter (where c.kind = 'outside'), 0)
  into v_mat, v_conv, v_over, v_outside
  from erp.cost_inputs i join erp.cost_centers c on c.id = i.center_id where i.month_id = p_month;
  v_prod := v_mat + v_conv + v_over;
  select coalesce(sum((x->>'cost')::numeric), 0) into v_finished from jsonb_array_elements(coalesce(v_products, '[]')) x;
  select coalesce(sum((x->>'wip_value')::numeric), 0), coalesce(sum((x->>'open_wip')::numeric), 0),
         coalesce(sum((x->>'abnormal_cost')::numeric), 0)
  into v_wip_close, v_wip_open, v_abn from jsonb_array_elements(coalesce(v_steps, '[]')) x;

  -- El almacén de productos terminados a precio medio ponderado, con la existencia inicial del mes anterior cerrado:
  -- coste medio = (valor inicial + coste del mes) / (cajas iniciales + producidas); valor final = cajas finales × valor
  -- total / cajas totales, redondeado a céntimos
  select jsonb_agg(jsonb_build_object('product', z.code, 'opening_boxes', z.ob, 'opening_value', z.ov, 'produced', z.boxes,
           'production_cost', z.cost, 'sold', z.sold, 'closing_boxes', z.ob + z.boxes - z.sold,
           'unit_cost', round((z.ov + z.cost) / nullif(z.ob + z.boxes, 0), 6),
           'closing_value', coalesce(round((z.ob + z.boxes - z.sold) * (z.ov + z.cost) / nullif(z.ob + z.boxes, 0), 2), 0))
           order by z.sort, z.code) into v_wh
  from (
    select p.code, p.sort, (x->>'boxes')::numeric as boxes, (x->>'cost')::numeric as cost, coalesce((x->>'sold')::numeric, 0) as sold,
           coalesce(v.closing_boxes, 0) as ob, coalesce(v.closing_value, 0) as ov
    from erp.cost_products p
    join jsonb_array_elements(coalesce(v_products, '[]')) x on x->>'product' = p.code
    left join erp.cost_valuations v on v.month_id = v_prev and v.product_id = p.id
    where p.company_id = m.company_id) z;

  -- Lo no incorporable, por centro y cuenta
  select jsonb_agg(jsonb_build_object('center', c.code, 'account', i.account, 'description', i.description, 'amount', i.amount)
                   order by c.code, i.sort) into v_out
  from erp.cost_inputs i join erp.cost_centers c on c.id = i.center_id where i.month_id = p_month and c.kind = 'outside';

  -- El cuadre: por cuenta del grupo 6, la analítica frente a la financiera del mes. Cada subcuenta de la financiera va
  -- a la cuenta de la analítica que más se le parece (el prefijo más largo); lo que no encaja sale en «6» (otras).
  with codes as (select distinct i.account as code from erp.cost_inputs i where i.month_id = p_month),
  ana as (select i.account as code, sum(i.amount) as amount from erp.cost_inputs i where i.month_id = p_month group by i.account),
  fin_lines as (
    select g.account_no, sum(l.debit - l.credit) as amount
    from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
    where e.company_id = m.company_id and e.status = 'posted' and e.entry_type = 'normal'
      and e.posting_date between v_from and v_to and g.account_no like '6%'
    group by g.account_no),
  fin as (
    select coalesce((select c.code from codes c where fl.account_no like c.code || '%' order by length(c.code) desc limit 1), '6') as code,
           sum(fl.amount) as amount
    from fin_lines fl group by 1),
  rows as (
    select coalesce(a.code, f.code) as code, coalesce(a.amount, 0) as analytic, coalesce(f.amount, 0) as financial
    from ana a full join fin f on f.code = a.code)
  select jsonb_agg(jsonb_build_object('account', r.code, 'analytic', r.analytic, 'financial', r.financial,
                   'difference', r.analytic - r.financial,
                   'name', (select g.name from erp.gl_accounts g where g.company_id = m.company_id and g.account_no = r.code limit 1),
                   'name_en', (select g.name_en from erp.gl_accounts g where g.company_id = m.company_id and g.account_no = r.code limit 1))
                   order by r.code), coalesce(sum(r.financial), 0)
  into v_balance, v_fin from rows r;

  return jsonb_build_object(
    'month', jsonb_build_object('id', m.id, 'company_id', m.company_id, 'year', m.year, 'month', m.month, 'status', m.status,
               'from', v_from, 'to', v_to, 'previous_closed', v_ready,
               'close_entry', (select jsonb_build_object('id', e.id, 'entry_no', e.entry_no, 'date', e.posting_date)
                               from erp.journal_entries e where e.id = m.close_entry_id),
               'reverse_entry', (select jsonb_build_object('id', e.id, 'entry_no', e.entry_no, 'date', e.posting_date)
                                 from erp.journal_entries e where e.id = m.reverse_entry_id),
               'wip_entry', (select jsonb_build_object('id', e.id, 'entry_no', e.entry_no, 'date', e.posting_date)
                             from erp.journal_entries e where e.id = m.wip_entry_id),
               'wip_reverse_entry', (select jsonb_build_object('id', e.id, 'entry_no', e.entry_no, 'date', e.posting_date)
                                     from erp.journal_entries e where e.id = m.wip_reverse_entry_id)),
    'steps', coalesce(v_steps, '[]'), 'products', coalesce(v_products, '[]'), 'scrap', coalesce(v_scrap, '[]'),
    'wip', coalesce(v_wip, '[]'), 'warehouse', coalesce(v_wh, '[]'),
    'outside', coalesce(v_out, '[]'),
    'totals', jsonb_build_object('materials', v_mat, 'conversion', v_conv, 'overhead', v_over, 'production', v_prod,
               'outside', v_outside, 'analytic', v_prod + v_outside, 'financial', v_fin, 'difference', v_prod + v_outside - v_fin,
               'finished', v_finished, 'wip_closing', v_wip_close, 'wip_opening', v_wip_open, 'abnormal', v_abn,
               'wip_variation', v_wip_close - v_wip_open),
    -- Dónde ha ido el coste incurrido en fábrica: terminado + en curso (variación) + merma anormal = incurrido
    'destination', jsonb_build_object('incurred', v_prod, 'finished', v_finished, 'wip', v_wip_close, 'wip_opening', v_wip_open,
               'abnormal', v_abn, 'outside', v_outside, 'difference', v_prod + v_wip_open - v_finished - v_wip_close - v_abn),
    'balance', coalesce(v_balance, '[]'),
    'balanced', coalesce(v_balance, '[]') <> '[]'::jsonb
                and not exists (select 1 from jsonb_array_elements(v_balance) b where (b->>'difference')::numeric <> 0),
    'valuations', coalesce((select jsonb_agg(jsonb_build_object('product', p.code, 'opening_boxes', v.opening_boxes,
                      'opening_value', v.opening_value, 'produced', v.produced, 'production_cost', v.production_cost,
                      'sold', v.sold, 'closing_boxes', v.closing_boxes, 'unit_cost', v.unit_cost, 'closing_value', v.closing_value)
                      order by p.sort, p.code)
                    from erp.cost_valuations v join erp.cost_products p on p.id = v.product_id where v.month_id = m.id), '[]'));
end $function$
;
