-- =====================================================================
-- erp.budget_model_fill · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0136_budget_engines   →   la vigente es la de 0136_budget_engines
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_model_fill(p_model uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare b erp.budget_models; h jsonb; o jsonb; v_result numeric; v_credit numeric; q int; v_due numeric; n int; v_id uuid; v_ss numeric; v_wk numeric; v_ir numeric;
begin
  select * into b from erp.budget_models where id = p_model; h := b.assumptions;
  perform erp.budget_check_assumptions(b.engine, h);
  perform erp.budget_check_engine(b.company_id, b.year, b.engine, h);
  delete from erp.budget_model_lines where model_id = b.id;
  delete from erp.budget_cash_lines where model_id = b.id;
  -- La fábrica: el presupuesto por cajas de la v0.85.0, tal cual
  if b.engine = 'factory' then
    select id into v_id from erp.budgets where company_id = b.company_id and year = b.year;
    update erp.budget_models set built_at = now() where id = b.id;
    return erp.budget_cash_build(v_id);
  end if;

  if b.engine = 'retail' then perform erp.budget_engine_retail(b.id);
  elsif b.engine = 'online' then perform erp.budget_engine_online(b.id);
  elsif b.engine = 'hotel' then perform erp.budget_engine_hotel(b.id);
  elsif b.engine = 'services' then perform erp.budget_engine_services(b.id);
  else perform erp.budget_engine_construction(b.id); end if;
  if not exists (select 1 from erp.budget_model_lines where model_id = b.id and section = 'income' and amount > 0) then
    raise exception 'The budget has no income: there is no data from % and the assumptions do not give any', b.year - 1; end if;

  -- Los costes fijos: al mes, al día o al año, con su subida. La amortización no sale de caja.
  insert into erp.budget_model_lines (model_id, company_id, month, section, concept, label, label_en, sort, amount, tax, withholding, flow, party, item, cash_date, cash_concept, below)
  select b.id, b.company_id, x.m, 'fixed', x.kind, x.name, x.name_en, 100 + x.n, x.v, case when x.kind = 'cost' then round(x.v * x.tax / 100, 2) else 0 end,
         case when x.kind = 'cost' then round(x.v * x.wh / 100, 2) else 0 end,
         case x.kind when 'cost' then 'payment' when 'payroll' then 'payroll' else 'none' end,
         case when x.kind = 'cost' then case when x.days > 0 then 'suppliers' else 'creditors' end end, case when x.kind = 'depreciation' then 'fixed_assets' end,
         case when x.kind = 'cost' then erp.budget_due(b.year, x.m, 31, x.days) end, case when x.kind = 'cost' then case when x.days > 0 then 'purchases_other' else 'services' end end, x.below
  from (
    select g.m, f.n::int as n, coalesce(f.v->>'kind', 'cost') as kind, btrim(f.v->>'name') as name, f.v->>'name_en' as name_en, erp.budget_at(f.v->'tax', g.m) as tax, erp.budget_at(f.v->'withholding', g.m) as wh,
           coalesce((f.v->>'days')::int, 0) as days, coalesce((f.v->>'below')::boolean, false) as below,
           case coalesce(f.v->>'per', 'month')
             when 'year' then erp.budget_part(round(erp.budget_at(f.v->'amount', 1) * (1 + erp.budget_at(f.v->'growth', 1) / 100), 2), g.m, 12)
             when 'day' then round(erp.budget_at(f.v->'amount', g.m) * extract(day from make_date(b.year, g.m, 1) + interval '1 month' - interval '1 day') * (1 + erp.budget_at(f.v->'growth', g.m) / 100), 2)
             else round(erp.budget_at(f.v->'amount', g.m) * (1 + erp.budget_at(f.v->'growth', g.m) / 100), 2) end as v
    from generate_series(1, 12) g(m), jsonb_array_elements(coalesce(h->'fixed', '[]')) with ordinality f(v, n)) x where x.v <> 0;

  -- El impuesto sobre sociedades del año, si hay beneficio: queda como deuda (se paga en julio del año siguiente)
  select sum(case when section = 'income' then amount else -amount end) into v_result from erp.budget_model_lines where model_id = b.id and section in ('income', 'variable', 'fixed');
  insert into erp.budget_model_lines (model_id, company_id, month, section, concept, sort, amount, flow, item)
  select b.id, b.company_id, 12, 'tax', 'corporate_tax', 999, round(v_result * erp.budget_at(h->'tax_rate', 12, 25) / 100, 2), 'none', 'corporate_tax'
  where round(v_result * erp.budget_at(h->'tax_rate', 12, 25) / 100, 2) > 0;

  -- Las líneas de caja de lo que se cobra y se paga: el importe y su impuesto (477 o 472), en la misma fecha. Lo que se
  -- compensa en la misma fecha y fila (un depósito, una retención de garantía) va neto.
  insert into erp.budget_cash_lines (model_id, company_id, accrual_month, concept, account, amount, cash_date, kind, party)
  select b.id, b.company_id, z.month, z.concept, z.account, abs(z.v), z.cash_date, case when z.v >= 0 then 'collection' else 'payment' end, z.party
  from (
    select l.month, l.cash_concept as concept, x.account, l.cash_date, l.party, sum(case when l.flow = 'collection' then x.v else -x.v end) as v
    from erp.budget_model_lines l
    cross join lateral (values (case l.party when 'customers' then '430' when 'suppliers' then '400' else '410' end, l.amount - l.withholding),
                               (case when l.party = 'customers' then '477' else '472' end, l.tax)) x(account, v)
    where l.model_id = b.id and l.flow in ('collection', 'payment') and x.v <> 0
    group by 1, 2, 3, 4, 5) z where z.v <> 0;

  -- La nómina: del coste sale la Seguridad Social de la empresa; del bruto, la del trabajador y el IRPF; el resto, el neto
  v_ss := coalesce((h#>>'{payroll,ss_share}')::numeric, 24); v_wk := coalesce((h#>>'{payroll,worker}')::numeric, 6.35); v_ir := coalesce((h#>>'{payroll,irpf}')::numeric, 15);
  insert into erp.budget_cash_lines (model_id, company_id, accrual_month, concept, account, amount, cash_date, kind, party)
  select b.id, b.company_id, g.month, y.concept, y.account, y.v, erp.budget_cash_date(b.year, g.month, y.rule, null, 20), 'payment', y.party
  from (select l.month, sum(l.amount) as total, round(sum(l.amount) * v_ss / 100, 2) as ss from erp.budget_model_lines l where l.model_id = b.id and l.flow = 'payroll' group by l.month) g
  cross join lateral (select g.total - g.ss as gross, round((g.total - g.ss) * v_wk / 100, 2) as worker, round((g.total - g.ss) * v_ir / 100, 2) as irpf) p
  cross join lateral (values ('payroll_net', '465', p.gross - p.worker - p.irpf, 'month_end', 'staff'), ('ss_employer', '476', g.ss, 'next_month', 'social_security'),
                             ('ss_worker', '476', p.worker, 'next_month', 'social_security'), ('irpf', '4751', p.irpf, 'quarter', 'tax_irpf')) y(concept, account, v, rule, party)
  where y.v <> 0;
  -- La retención del alquiler, con el IRPF del trimestre
  insert into erp.budget_cash_lines (model_id, company_id, accrual_month, concept, account, amount, cash_date, kind, party)
  select b.id, b.company_id, l.month, 'irpf', '4751', sum(l.withholding), erp.budget_cash_date(b.year, l.month, 'quarter', null, 20), 'payment', 'tax_irpf'
  from erp.budget_model_lines l where l.model_id = b.id and l.withholding <> 0 group by l.month;

  -- Lo que venía del año anterior: facturas abiertas en su vencimiento, impuestos y Seguridad Social en su plazo. Lo que
  -- no tiene fecha (o ya está deteriorado) se queda en el balance.
  select coalesce(jsonb_object_agg(item, amount), '{}') into o from erp.budget_opening(b.company_id, b.year);
  insert into erp.budget_cash_lines (model_id, company_id, accrual_month, concept, account, amount, cash_date, kind, party)
  select b.id, b.company_id, 0, case when i.invoice_type = 'sale' then 'sales' when i.partner_account_no like '40%' then 'purchases_other' else 'services' end,
         case when i.invoice_type = 'sale' then '430' when i.partner_account_no like '40%' then '400' else '410' end, sum(i.pending), greatest(i.due_date, make_date(b.year, 1, 1)),
         case when i.invoice_type = 'sale' then 'collection' else 'payment' end,
         case when i.invoice_type = 'sale' then 'customers' when i.partner_account_no like '40%' then 'suppliers' else 'creditors' end
  from erp.open_items(b.company_id, make_date(b.year - 1, 12, 31)) i
  where i.pending > 0 and not exists (select 1 from erp.receivable_impairments d where d.invoice_id = i.invoice_id)
  group by i.invoice_type, 4, 5, 9, 7;
  insert into erp.budget_cash_lines (model_id, company_id, accrual_month, concept, account, amount, cash_date, kind, party)
  select b.id, b.company_id, 0, x.concept, x.account, -(o->>x.party)::numeric, x.d, 'payment', x.party
  from (values ('payroll_net', '465', 'staff', make_date(b.year, 1, 31)), ('ss_employer', '476', 'social_security', make_date(b.year, 1, 31)),
               ('irpf', '4751', 'tax_irpf', make_date(b.year, 1, 20)), ('igic', '4750', 'tax_igic', make_date(b.year, 1, 20)), ('corporate_tax', '4752', 'corporate_tax', make_date(b.year, 7, 25))) x(concept, account, party, d)
  where (o->>x.party)::numeric < 0;
  -- Las retenciones de garantía que vencen este año
  insert into erp.budget_cash_lines (model_id, company_id, accrual_month, concept, account, amount, cash_date, kind, party)
  select b.id, b.company_id, 0, 'retentions', case r.side when 'sale' then '430' else '400' end, sum(r.amount - r.released), greatest(r.due_date, make_date(b.year, 1, 1)),
         case r.side when 'sale' then 'collection' else 'payment' end, case r.side when 'sale' then 'retentions_in' else 'retentions_out' end
  from erp.retentions r where r.company_id = b.company_id and r.posting_date < make_date(b.year, 1, 1) and r.due_date <= make_date(b.year, 12, 31)
  group by r.side, r.due_date having sum(r.amount - r.released) > 0;

  -- El IGIC de cada trimestre: repercutido − soportado, menos lo que quedó a compensar
  v_credit := greatest(coalesce((o->>'tax_igic')::numeric, 0), 0);
  for q in 1..4 loop
    select coalesce(sum(case l.flow when 'collection' then l.tax else -l.tax end), 0) into v_due
    from erp.budget_model_lines l where l.model_id = b.id and l.month between q * 3 - 2 and q * 3;
    v_due := v_due - v_credit; v_credit := greatest(-v_due, 0);
    if v_due > 0 then
      insert into erp.budget_cash_lines (model_id, company_id, accrual_month, concept, account, amount, cash_date, kind, party)
      values (b.id, b.company_id, q * 3, 'igic', '4750', v_due, erp.budget_cash_date(b.year, q * 3, 'quarter', null, 20), 'payment', 'tax_igic');
    end if;
  end loop;

  update erp.budget_models set built_at = now() where id = b.id;
  select count(*) into n from erp.budget_cash_lines where model_id = b.id;
  return n;
end $function$
;
