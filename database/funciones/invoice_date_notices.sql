-- =====================================================================
-- erp.invoice_date_notices · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0158_operation_date   →   la vigente es la de 0158_operation_date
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
    'unbilled', (select jsonb_agg(jsonb_build_object('account_no', x.account_no, 'name', x.name, 'balance', x.balance) order by x.account_no)
                 from (select g.account_no, g.name, sum(l.debit - l.credit) as balance
                       from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id and e.status = 'posted'
                       join erp.gl_accounts g on g.id = l.gl_account_id
                       where l.company_id = p_company and g.account_no like '4309%'
                         and e.posting_date <= (date_trunc('month', p_operation_date) + interval '1 month - 1 day')::date
                       group by g.account_no, g.name having sum(l.debit - l.credit) > 0) x))
  where erp.can_read(p_company) and p_operation_date < p_invoice_date;
$function$
;
