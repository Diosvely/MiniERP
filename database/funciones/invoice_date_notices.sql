-- =====================================================================
-- erp.invoice_date_notices · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0158_operation_date 0159_advances_numbering   →   la vigente es la de 0159_advances_numbering
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.invoice_date_notices(p_company uuid, p_invoice_date date, p_operation_date date)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select jsonb_build_object(
    -- RD 1619/2012, art. 11: a un empresario o profesional, antes del día 16 del mes siguiente
    'late', case when p_invoice_date > (date_trunc('month', p_operation_date) + interval '1 month 14 days')::date
                 then jsonb_build_object('deadline', (date_trunc('month', p_operation_date) + interval '1 month 14 days')::date) end,
    'settled', (select jsonb_build_object('tax_type', s.tax_type, 'quarter', s.quarter, 'year', s.year) from erp.tax_settlements s
                where s.company_id = p_company and s.status = 'posted' and p_operation_date <= s.period_end order by s.period_end desc limit 1),
    -- lo que al acabar ese mes estaba apuntado como venta sin facturar: con la factura, el ingreso saldría dos veces
    'unbilled', erp.unbilled_sales(p_company, (date_trunc('month', p_operation_date) + interval '1 month - 1 day')::date))
  where erp.can_read(p_company) and p_operation_date < p_invoice_date;
$function$
;
