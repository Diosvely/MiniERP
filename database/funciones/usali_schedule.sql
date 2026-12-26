-- =====================================================================
-- erp.usali_schedule · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0147_usali_statement   →   la vigente es la de 0147_usali_statement
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.usali_schedule(p_company uuid, p_month date DEFAULT NULL::date, p_line text DEFAULT 'rooms'::text, p_compare boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare m date; v_cells jsonb; v_cols text[]; v_base jsonb; v_own boolean; v_sections jsonb; v_result jsonb; v_fam int;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_line is null or not exists (select 1 from erp.usali_lines() l where l.code = p_line) then raise exception 'Unknown line of the USALI statement: %', p_line; end if;
  m := erp.usali_month(p_company, p_month);
  select coalesce(jsonb_agg(to_jsonb(c)), '[]') into v_cells from erp.usali_cells(p_company, m, p_compare) c;
  select array_agg(q.c order by q.o) into v_cols from unnest(array['m', 'mb', 'ytd', 'yb', 'mp', 'yp']) with ordinality q(c, o)
  where q.c in ('m', 'ytd') or q.c in ('mb', 'yb') and exists (select 1 from jsonb_array_elements(v_cells) x where x->>'col' = 'yb') or q.c in ('mp', 'yp') and exists (select 1 from jsonb_array_elements(v_cells) x where x->>'col' = 'yp');
  v_own := exists (select 1 from jsonb_array_elements(v_cells) x where x->>'line' = p_line and x->>'section' = 'revenue') and exists (select 1 from erp.usali_lines() l where l.code = p_line and l.block = 'operating');
  select jsonb_object_agg(k.col, coalesce((select sum((x->>'amount')::numeric) from jsonb_array_elements(v_cells) x join erp.usali_lines() l on l.code = x->>'line'
      where x->>'col' = k.col and x->>'section' = 'revenue' and l.block = 'operating' and (not v_own or x->>'line' = p_line)), 0)) into v_base from unnest(v_cols) k(col);
  with c as (select x.col, x.section, x.account_no, x.name, x.name_en, x.concept, x.amount * case when x.section = 'revenue' then 1 else -1 end as v
             from jsonb_to_recordset(v_cells) as x(col text, line text, section text, account_no text, name text, name_en text, concept text, amount numeric) where x.line = p_line),
  ln as (select c.section, coalesce(c.account_no, c.name) as k, c.account_no, max(c.name) as name, max(c.name_en) as name_en from c group by 1, 2, 3),
  lv as (select ln.section, ln.account_no, ln.k, ln.name, ln.name_en, jsonb_object_agg(q.col, q.v) as vals, jsonb_object_agg(q.col, round(100 * q.v / nullif((v_base->>q.col)::numeric, 0), 2)) as pct
         from ln cross join lateral (select k.col, coalesce((select sum(c.v) from c where c.col = k.col and c.section = ln.section and coalesce(c.account_no, c.name) = ln.k), 0) as v from unnest(v_cols) k(col)) q group by 1, 2, 3, 4, 5),
  sv as (select s.code, s.o, jsonb_object_agg(q.col, q.v) as vals, jsonb_object_agg(q.col, round(100 * q.v / nullif((v_base->>q.col)::numeric, 0), 2)) as pct
         from (values ('revenue', 1), ('cogs', 2), ('labor', 3), ('other', 4)) s(code, o) cross join lateral (select k.col, coalesce((select sum(c.v) from c where c.col = k.col and c.section = s.code), 0) as v from unnest(v_cols) k(col)) q
         where exists (select 1 from ln where ln.section = s.code) group by 1, 2)
  select coalesce(jsonb_agg(jsonb_build_object('code', sv.code, 'values', sv.vals, 'pct', sv.pct, 'lines', (select jsonb_agg(jsonb_build_object('account_no', lv.account_no, 'name', lv.name, 'name_en', lv.name_en, 'values', lv.vals, 'pct', lv.pct) order by lv.k) from lv where lv.section = sv.code)) order by sv.o), '[]') into v_sections from sv;
  select jsonb_build_object('values', jsonb_object_agg(q.col, q.v), 'pct', jsonb_object_agg(q.col, round(100 * q.v / nullif((v_base->>q.col)::numeric, 0), 2))) into v_result
  from (select k.col, coalesce((select sum((x->>'amount')::numeric) from jsonb_array_elements(v_cells) x where x->>'col' = k.col and x->>'line' = p_line), 0) as v from unnest(v_cols) k(col)) q;
  -- comida y bebida por separado: solo si hay más de una familia de mercancía en el departamento
  select count(distinct g.id) into v_fam from erp.goods_families g join erp.gl_accounts a on a.id = g.purchase_account_id where g.company_id = p_company and exists (select 1 from jsonb_array_elements(v_cells) x where x->>'line' = p_line and x->>'account_no' = a.account_no);
  return jsonb_build_object('month', m, 'line', p_line, 'columns', to_jsonb(v_cols), 'base', case when v_own then 'department' else 'total' end, 'sections', v_sections, 'result', v_result, 'families', v_fam,
    'recipes', exists (select 1 from erp.recipes r where r.company_id = p_company));
end $function$
;
