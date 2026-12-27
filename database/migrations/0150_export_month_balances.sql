-- =====================================================================
-- 0150 · API DE EXPORTACIÓN: los saldos por mes, de una sola empresa · v1.12.1 (ADR 0123)
-- ---------------------------------------------------------------------
-- En Supabase, /control se pasaba de los 8 segundos: contaba los saldos con bi.fact_saldos_mes, que suma los ejercicios de todas las demo
-- antes de filtrar y recorre todos los apuntes de la base (de 2,4 a 6,2 segundos). Aquí, la misma cuenta para una empresa y un ejercicio,
-- con la función que ya usan el Balance y la PyG (erp.fs_classified_at). La fase 132 comprueba que las dos dan lo mismo.
-- La vista que lee Power BI no cambia. Re-ejecutable.
-- =====================================================================

create or replace function bi.f_saldos_mes(p_company uuid, p_year int)
returns table (empresa_id uuid, ejercicio int, fin_mes date, cuenta_id uuid, subcuenta text, estado text, clave_hoja text, saldo numeric, importe numeric)
language sql stable security definer set search_path = erp, public set jit = off as $$
  with meses as (
    select fy.company_id, fy.year, array_agg(least((date_trunc('month', m) + interval '1 month - 1 day')::date, fy.ending_date) order by m) as fines
    from erp.fiscal_years fy, generate_series(date_trunc('month', fy.starting_date), fy.ending_date, interval '1 month') m
    where fy.company_id = p_company and fy.year = p_year and fy.company_id in (select bi.demo_companies())
    group by 1, 2
  )
  select m.company_id, m.year, c.at, g.id, c.account_no, s.st, s.st || '|' || c.line_code, c.balance, c.amount
  from meses m
  cross join (values ('balance'), ('pyg')) s(st)
  cross join lateral erp.fs_classified_at(m.company_id, m.year, s.st, m.fines) c
  join erp.gl_accounts g on g.company_id = m.company_id and g.account_no = c.account_no;
$$;
revoke all on function bi.f_saldos_mes(uuid, int) from public, anon, authenticated;
grant execute on function bi.f_saldos_mes(uuid, int) to powerbi_reader;

update erp.export_contract set source_function = 'bi.f_saldos_mes' where entity = 'fact_saldos_mes';

-- Los totales para comprobar lo descargado. Pide permiso sobre control_estados
create or replace function erp.export_control(p_key text, p_company uuid, p_year int)
returns json language plpgsql security definer set search_path = erp, public set jit = off as $$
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
  select count(*) into n_sal from bi.f_saldos_mes(p_company, p_year);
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
end $$;
