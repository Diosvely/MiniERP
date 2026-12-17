-- =====================================================================
-- erp.stock_line_nondeductible · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0121_job_order_costing   →   la vigente es la de 0121_job_order_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_line_nondeductible(p_invoice uuid, p_line integer)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  with l as (select il.line_no, il.tax_code, il.sign * il.amount as amt from erp.invoice_lines il where il.invoice_id = p_invoice),
  t as (select tl.tax_code, tl.tax_amount + coalesce(tl.surcharge_amount, 0) - coalesce(tl.deductible_amount, 0) as nd
        from erp.invoice_tax_lines tl where tl.invoice_id = p_invoice),
  c as (select l.*, t.nd, sum(l.amt) over (partition by l.tax_code order by l.line_no) as cum, sum(l.amt) over (partition by l.tax_code) as tot
        from l join t on t.tax_code = l.tax_code)
  select coalesce((select case when c.tot <> 0 and c.nd <> 0 then round(c.nd * c.cum / c.tot, 2) - round(c.nd * (c.cum - c.amt) / c.tot, 2) else 0 end
                   from c where c.line_no = p_line), 0);
$function$
;
