-- =====================================================================
-- erp.export_control · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0148_public_export_api   →   la vigente es la de 0148_public_export_api
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.export_control(p_key text, p_company uuid, p_year integer)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare a record; v_error text; ap record; v_est json; n_est int; n_sal int; n_flu int;
begin
  select * into a from erp.export_authorize(p_key, 'control', 'control_estados', p_company);
  if a.error is not null then return json_build_object('error', a.error); end if;
  if p_company is null or p_year is null then
    perform erp.export_log_add(a.key_id, 'control', 'control_estados', p_company, 'bad_params');
    return json_build_object('error', 'bad_params');
  end if;
  select count(*) as n, coalesce(sum(f.debe), 0) as debe, coalesce(sum(f.haber), 0) as haber into ap
  from bi.fact_apuntes f where f.empresa_id = p_company and f.ejercicio = p_year;
  select count(*) into n_sal from bi.fact_saldos_mes f where f.empresa_id = p_company and f.ejercicio = p_year;
  select count(*) into n_flu from bi.f_flujos(p_company, p_year);
  with e as materialized (select * from bi.f_control_estados(p_company, p_year))
  select (select count(*) from e), (select json_agg(json_build_object('fecha', x.fecha, 'activo', x.activo, 'patrimonio_neto_y_pasivo', x.pnp, 'resultado', x.res) order by x.fecha)
          from (select e.fecha, max(e.importe) filter (where e.clave_linea = 'balance|ACT') as activo, max(e.importe) filter (where e.clave_linea = 'balance|PNP') as pnp,
                       max(e.importe) filter (where e.clave_linea = 'pyg|PD') as res
                from e where e.estado in ('balance', 'pyg') group by e.fecha) x)
    into n_est, v_est;
  perform erp.export_log_add(a.key_id, 'control', 'control_estados', p_company, 'ok', 1);
  return json_build_object('entity', 'control', 'company_id', p_company, 'year', p_year, 'generated_at', erp.export_now(),
    'apuntes', json_build_object('filas', ap.n, 'debe', ap.debe, 'haber', ap.haber, 'diferencia', ap.debe - ap.haber),
    'filas', json_build_object('fact_saldos_mes', n_sal, 'fact_flujos', n_flu, 'control_estados', n_est),
    'estados', coalesce(v_est, '[]'::json));
end $function$
;
