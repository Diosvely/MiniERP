-- =====================================================================
-- 0151 · «PREGÚNTALE A TU EMPRESA» · v1.14.0 (ADR 0126)
-- ---------------------------------------------------------------------
--   1. La API de exportación da más totales para comprobar lo descargado: los dos estados de flujos y los apuntes por mes (AF-158).
--   2. erp.chat_tool: la única puerta del chat del panel de IA a los datos. Siete consultas de solo lectura sobre funciones que ya usan
--      las pantallas, con la sesión del usuario. Es STABLE: PostgreSQL rechaza cualquier escritura desde ella.
-- Sin tablas nuevas: la conversación no se guarda. Re-ejecutable.
-- =====================================================================

-- ---------- 1. Los totales para comprobar lo descargado ----------
-- Campos nuevos (el contrato no cambia de versión): «flujos» y «apuntes_mes». Pide permiso sobre control_estados
create or replace function erp.export_control(p_key text, p_company uuid, p_year int)
returns json language plpgsql security definer set search_path = erp, public set jit = off as $$
declare a record; v_error text; ap record; v_est json; v_flu json; n_est int; n_sal int; n_flu int;
begin
  select * into a from erp.export_authorize(p_key, 'control', 'control_estados', p_company);
  if a.error is not null then return json_build_object('error', a.error); end if;
  if p_company is null or p_year is null then
    perform erp.export_log_add(a.key_id, 'control', 'control_estados', p_company, 'bad_params');
    return json_build_object('error', 'bad_params');
  end if;
  -- una sola lectura de los apuntes: por mes, y el total sale de sumar los meses
  select coalesce(sum(m.n), 0) as n, coalesce(sum(m.debe), 0) as debe, coalesce(sum(m.haber), 0) as haber,
         coalesce(json_agg(json_build_object('fin_mes', m.fin_mes, 'filas', m.n, 'debe', m.debe, 'haber', m.haber, 'diferencia', m.debe - m.haber) order by m.fin_mes), '[]'::json) as meses into ap
  from (select (date_trunc('month', f.fecha) + interval '1 month - 1 day')::date as fin_mes, count(*) as n, sum(f.debe) as debe, sum(f.haber) as haber
        from bi.fact_apuntes f where f.empresa_id = p_company and f.ejercicio = p_year group by 1) m;
  select count(*) into n_sal from bi.f_saldos_mes(p_company, p_year);
  select count(*) into n_flu from bi.f_flujos(p_company, p_year);
  with e as materialized (select * from bi.f_control_estados(p_company, p_year))
  select (select count(*) from e), (select json_agg(json_build_object('fecha', x.fecha, 'activo', x.activo, 'patrimonio_neto_y_pasivo', x.pnp, 'resultado', x.res) order by x.fecha)
          from (select e.fecha, max(e.importe) filter (where e.clave_linea = 'balance|ACT') as activo, max(e.importe) filter (where e.clave_linea = 'balance|PNP') as pnp,
                       max(e.importe) filter (where e.clave_linea = 'pyg|PD') as res
                from e where e.estado in ('balance', 'pyg') group by e.fecha) x),
         (select json_agg(json_build_object('estado', e.estado, 'clave_linea', e.clave_linea, 'importe', e.importe) order by e.estado, e.clave_linea) from e where e.estado in ('efe_directo', 'efe_indirecto'))
    into n_est, v_est, v_flu;
  perform erp.export_log_add(a.key_id, 'control', 'control_estados', p_company, 'ok', 1);
  return json_build_object('entity', 'control', 'company_id', p_company, 'year', p_year, 'generated_at', erp.export_now(),
    'apuntes', json_build_object('filas', ap.n, 'debe', ap.debe, 'haber', ap.haber, 'diferencia', ap.debe - ap.haber),
    'apuntes_mes', ap.meses,
    'filas', json_build_object('fact_saldos_mes', n_sal, 'fact_flujos', n_flu, 'control_estados', n_est),
    'estados', coalesce(v_est, '[]'::json), 'flujos', coalesce(v_flu, '[]'::json));
end $$;
