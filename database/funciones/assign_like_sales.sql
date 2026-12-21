-- =====================================================================
-- erp.assign_like_sales · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0133_online_store_case   →   la vigente es la de 0133_online_store_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.assign_like_sales(p_family uuid, p_account uuid)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  insert into erp.account_departments (company_id, gl_account_id, department_id)
  select f.company_id, p_account, ad.department_id from erp.goods_families f
  join erp.account_departments ad on ad.company_id = f.company_id and ad.gl_account_id = f.sales_account_id
  where f.id = p_family on conflict do nothing;
$function$
;
