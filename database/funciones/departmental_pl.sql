-- =====================================================================
-- erp.departmental_pl · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0132_hotel_case   →   la vigente es la de 0132_hotel_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.departmental_pl(p_company uuid, p_year integer, p_month integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_from date; v_to date; v_mv jsonb; v_depts jsonb; v_un jsonb; v_t jsonb; v_pyg numeric;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is not null and p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, coalesce(p_month, 1), 1);
  v_to := case when p_month is null then make_date(p_year, 12, 31) else (v_from + interval '1 month')::date - 1 end;
  -- lo que se movió en el periodo en cada subcuenta de los grupos 6 y 7 (sin el cierre), con su departamento
  select coalesce(jsonb_agg(jsonb_build_object('account_id', x.id, 'account_no', x.account_no, 'name', x.name, 'name_en', x.name_en,
           'department_id', x.department_id, 'revenue', x.revenue, 'cost', x.cost)), '[]'::jsonb) into v_mv
  from (select g.id, g.account_no, g.name, g.name_en, ad.department_id,
               case when g.account_no like '7%' then sum(l.credit - l.debit) else 0 end as revenue,
               case when g.account_no like '6%' then sum(l.debit - l.credit) else 0 end as cost
        from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
        left join erp.account_departments ad on ad.company_id = p_company and ad.gl_account_id = g.id
        where j.company_id = p_company and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between v_from and v_to
          and g.account_no ~ '^[67]'
        group by g.id, g.account_no, g.name, g.name_en, ad.department_id
        having sum(l.debit - l.credit) <> 0) x;
  with t as (select * from jsonb_to_recordset(v_mv) as t(account_id uuid, account_no text, name text, name_en text, department_id uuid,
                                                         revenue numeric, cost numeric))
  select coalesce(jsonb_agg(q.x order by (q.x->>'sort')::int, q.x->>'code'), '[]'::jsonb) into v_depts from (
    select jsonb_build_object('code', d.code, 'name', d.name, 'name_en', d.name_en, 'kind', d.kind, 'role', d.role, 'sort', d.sort,
      'revenue', coalesce(sum(t.revenue), 0), 'costs', coalesce(sum(t.cost), 0), 'result', coalesce(sum(t.revenue - t.cost), 0),
      'lines', coalesce(jsonb_agg(jsonb_build_object('account_no', t.account_no, 'name', t.name, 'name_en', t.name_en,
                 'revenue', t.revenue, 'cost', t.cost) order by t.account_no) filter (where t.account_id is not null), '[]'::jsonb)) as x
    from erp.departments d left join t on t.department_id = d.id
    where d.company_id = p_company group by d.id) q;
  with t as (select * from jsonb_to_recordset(v_mv) as t(account_no text, name text, name_en text, department_id uuid, revenue numeric, cost numeric))
  select jsonb_build_object('revenue', coalesce(sum(t.revenue), 0), 'costs', coalesce(sum(t.cost), 0), 'result', coalesce(sum(t.revenue - t.cost), 0),
    'lines', coalesce(jsonb_agg(jsonb_build_object('account_no', t.account_no, 'name', t.name, 'name_en', t.name_en, 'revenue', t.revenue,
               'cost', t.cost) order by t.account_no), '[]'::jsonb))
    into v_un from t where t.department_id is null;
  select coalesce(sum(revenue - cost), 0) into v_pyg from jsonb_to_recordset(v_mv) as t(revenue numeric, cost numeric);
  select jsonb_build_object(
    'operating_revenue', coalesce(sum((x->>'revenue')::numeric) filter (where x->>'kind' = 'operating'), 0),
    'operating_result', coalesce(sum((x->>'result')::numeric) filter (where x->>'kind' = 'operating'), 0),
    'undistributed', coalesce(sum((x->>'result')::numeric) filter (where x->>'kind' = 'undistributed'), 0),
    'gop', coalesce(sum((x->>'result')::numeric) filter (where x->>'kind' in ('operating', 'undistributed')), 0),
    'below_gop', coalesce(sum((x->>'result')::numeric) filter (where x->>'kind' = 'below_gop'), 0),
    'unassigned', (v_un->>'result')::numeric) into v_t from jsonb_array_elements(v_depts) x;
  v_t := v_t || jsonb_build_object(
    'gop_pct', case when (v_t->>'operating_revenue')::numeric > 0 then round((v_t->>'gop')::numeric / (v_t->>'operating_revenue')::numeric * 100, 2) end,
    'result', (v_t->>'gop')::numeric + (v_t->>'below_gop')::numeric + (v_t->>'unassigned')::numeric,
    'pyg', v_pyg);
  v_t := v_t || jsonb_build_object('balanced', (v_t->>'result')::numeric = v_pyg);
  return jsonb_build_object('year', p_year, 'month', p_month, 'from', v_from, 'to', v_to, 'departments', v_depts,
    'unassigned', v_un, 'totals', v_t,
    'accounts', coalesce((select jsonb_agg(jsonb_build_object('account_no', g.account_no, 'name', g.name, 'department', d.code) order by g.account_no)
                 from erp.gl_accounts g left join erp.account_departments ad on ad.company_id = p_company and ad.gl_account_id = g.id
                 left join erp.departments d on d.id = ad.department_id
                 where g.company_id = p_company and g.account_type = 'posting' and g.account_no ~ '^[67]'
                   and (ad.department_id is not null
                        or exists (select 1 from jsonb_array_elements(v_mv) m where (m->>'account_id')::uuid = g.id))), '[]'::jsonb));
end $function$
;
