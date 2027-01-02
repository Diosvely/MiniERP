-- =====================================================================
-- erp.withholding_form_of · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0164_withholdings_when_due   →   la vigente es la de 0164_withholdings_when_due
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.withholding_form_of(p_company uuid, p_account uuid)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select coalesce((select string_agg(distinct w.form, '/' order by w.form) from erp.withholding_setup s join erp.withholding_codes w on w.code = s.withholding_code
                   where s.company_id = p_company and s.payable_account_id = p_account),
                  (select case when g.account_no like '47512%' then '123' else '111' end from erp.gl_accounts g where g.id = p_account));
$function$
;
