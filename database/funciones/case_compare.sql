-- =====================================================================
-- erp.case_compare · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0066_complete_case 0067_case_screen 0068_case_labels 0163_intra_eu_periods 0164_withholdings_when_due   →   la vigente es la de 0164_withholdings_when_due
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.case_compare(p_company uuid, p_case text DEFAULT NULL::text)
 RETURNS TABLE(kind text, code text, label text, label_en text, expected numeric, actual numeric, difference numeric, ok boolean, status text, sort integer)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_case erp.cases; v_ecpn jsonb; v_cit jsonb; v_open boolean;
  -- 0163: lo único que puede faltar cuando solo queda el impuesto sobre beneficios (y su parte en la 113)
  v_tax constant text[] := array['pyg.P18', 'pyg.PD', 'balance.PN', 'balance.PN.A1', 'balance.PN.A1.III', 'balance.PN.A1.VII', 'balance.PC', 'balance.PC.IV', 'balance.PC.IV.2', 'balance.PNP',
    'balance.PNC', 'balance.PNC.IV', 'ecpn.part_a.result', 'ecpn.part_a.total', 'ecpn.part_b.recognised.result', 'ecpn.part_b.other.reserves', 'ecpn.end', 'ecpn.balance_net_worth'];
begin
  if not erp.can_read(p_company) then raise exception 'Not allowed to read this company'; end if;
  select * into v_case from erp.cases where key = coalesce(p_case, (select case_key from erp.companies where id = p_company));
  if not found then raise exception 'No case loaded in this company'; end if;
  v_ecpn := erp.equity_statement(p_company, v_case.year);
  select r.result into v_cit from erp.corporate_tax_returns r join erp.fiscal_years fy on fy.id = r.fiscal_year_id
  where r.company_id = p_company and fy.year = v_case.year and r.status = 'posted';
  -- 0163: ¿quedan pasos del cierre, además del impuesto y del cierre mismo?
  v_open := v_cit is null and exists (select 1 from erp.case_progress(p_company) s where s.status = 'pending' and s.screen not in ('corporate_tax', 'closing'));
  return query
  with act as (
    select 'pyg' as k, s.code as c, s.label as l, s.label_en as le, s.amount as v from erp.financial_statement(p_company, v_case.year, 'pyg') s
    union all select 'balance', s.code, s.label, s.label_en, s.amount from erp.financial_statement(p_company, v_case.year, 'balance') s
    union all select 'cf_indirect', s.code, s.label, s.label_en, s.amount from erp.cash_flow_statement(p_company, v_case.year, 'indirect') s
    union all select 'cf_direct', s.code, s.label, s.label_en, s.amount from erp.cash_flow_statement(p_company, v_case.year, 'direct') s
    union all select 'tax_form', q || '.' || b.box, null, null, b.amount from generate_series(1, 4) q, erp.tax_form_boxes(p_company, v_case.year, q) b
    union all select 'withholding', q || '.' || w.form, null, null, sum(w.amount) from generate_series(1, 4) q, erp.withholding_summary(p_company, v_case.year, q) w
              where w.side = 'withheld' group by 1, 2)
  select y.kind, y.code, y.label, y.label_en, y.expected, y.actual, y.actual - y.expected, coalesce(y.actual = y.expected, false),
         -- 0163: una cifra que no existe no es un cero, y «pendiente» es solo lo que aún puede cambiar
         case when y.actual = y.expected then 'ok'
              when y.actual is null and not (y.kind = 'cit' and v_cit is null) then 'missing'
              when v_cit is null and (v_open or y.kind = 'cit' or y.kind || '.' || y.code = any(v_tax)) then 'pending' else 'diff' end, y.sort
  from (
    select x.kind, x.code, x.amount as expected, x.sort,
           (select max(a.l) from act a where a.k = x.kind and a.c = x.code) as label,
           (select max(a.le) from act a where a.k = x.kind and a.c = x.code) as label_en,
           case x.kind when 'ecpn' then (v_ecpn #>> string_to_array(x.code, '.'))::numeric
                                when 'cit' then (v_cit ->> x.code)::numeric
                                -- 0164: un trimestre sin retenciones que declarar es un cero, no una cifra que falta
                                when 'withholding' then coalesce((select sum(a.v) from act a where a.k = x.kind and a.c = x.code), case when x.code ~ '^[1-4]\.(111|115)$' then 0 end)
                                else (select sum(a.v) from act a where a.k = x.kind and a.c = x.code) end as actual
    from erp.case_expected x where x.case_key = v_case.key) y
  order by y.sort;
end $function$
;
