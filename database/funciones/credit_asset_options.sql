-- =====================================================================
-- erp.credit_asset_options · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0165_assets_by_invoice_line   →   la vigente es la de 0165_assets_by_invoice_line
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.credit_asset_options(p_invoice uuid)
 RETURNS TABLE(line_no integer, account_no text, description text, amount numeric, asset_id uuid, asset_code text, asset_name text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  with i as (select * from erp.invoices where id = p_invoice),
  l as (select x.line_no, x.gl_account_id, g.account_no, coalesce(x.description, '') as description, x.amount from erp.invoice_lines x join erp.gl_accounts g on g.id = x.gl_account_id
        where x.invoice_id = p_invoice and g.account_no ~ '^2[012]' and x.advance_invoice_id is null),
  f as (select a.id, a.code, a.name, a.cost, a.asset_account_id, case i.invoice_type when 'purchase' then a.invoice_line_no else a.disposal_line_no end as n
        from erp.fixed_assets a cross join i where case i.invoice_type when 'purchase' then a.invoice_id else a.disposal_invoice_id end = p_invoice)
  select l.line_no, l.account_no, l.description, l.amount, f.id, f.code, f.name from l left join f on f.n = l.line_no and f.asset_account_id = l.gl_account_id
  union all   -- fichas antiguas que no saben de qué línea salieron
  select null, g.account_no, '', f.cost, f.id, f.code, f.name from f join erp.gl_accounts g on g.id = f.asset_account_id where f.n is null
  order by 1 nulls last, 6;
$function$
;
