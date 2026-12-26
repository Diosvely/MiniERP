-- =====================================================================
-- erp.capacity_options · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.capacity_options(p_company uuid, p_date date DEFAULT NULL::date, p_params jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare c jsonb; k jsonb; n jsonb; r jsonb; m jsonb; v_lo text; v_hi text; x jsonb; y jsonb; v jsonb; v_bonus jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  k := erp.capacity_settings_of(p_company, p_params);
  c := erp.capacity_core(p_company, coalesce(p_date, erp.flash_default_date(p_company)));
  if not (c->>'ready')::boolean then return c; end if;
  n := erp.capacity_reading(c, k, 'norm'); r := erp.capacity_reading(c, k, 'real');
  if r is not null and n#>>'{options,A,hours}' <> r#>>'{options,A,hours}' then
    v_lo := case when (n#>>'{options,A,hours}')::numeric < (r#>>'{options,A,hours}')::numeric then 'norm' else 'real' end; v_hi := case v_lo when 'norm' then 'real' else 'norm' end;
    x := erp.capacity_overtime(c, k, v_lo); y := erp.capacity_overtime(c, k, v_hi);
    m := jsonb_build_object('low', v_lo, 'high', v_hi, 'low_hours', x->'covered', 'high_hours', y->'covered',
      -- se hacen las pocas y hacían falta las muchas: se pierden ventas. Se hacen las muchas y sobraban: se pagan de más
      'short', (select jsonb_build_object('units', (q.l->>'units')::numeric, 'amount', (q.l->>'amount')::numeric) from (select erp.capacity_loss(c, v_hi, x->'extra') as l) q),
      'over', jsonb_build_object('hours', (y->>'covered')::numeric - (x->>'covered')::numeric, 'amount', (y->>'cost')::numeric - (x->>'cost')::numeric));
  end if;
  v_bonus := case when c->>'engine' = 'factory' then erp.productivity_bonus(p_company, (c->>'month')::date, (c->>'data_date')::date) end;
  v := jsonb_build_object('per_unit', (k->>'bonus_per_unit')::numeric, 'to_date', v_bonus);
  return (c - 'posts' - 'people' - 'items' - 'pool' - 'seasonal') || jsonb_build_object('params', k, 'readings', jsonb_build_object('norm', n, 'real', r), 'bonus', v, 'mistake', m);
end $function$
;
