-- =====================================================================
-- erp.export_log_add · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0148_public_export_api   →   la vigente es la de 0148_public_export_api
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.export_log_add(p_key uuid, p_endpoint text, p_entity text, p_company uuid, p_status text, p_rows integer DEFAULT 0)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
begin
  -- lo que se rechaza sin clave, o por ir demasiado deprisa, se apunta como mucho 60 veces por minuto: el registro no se puede inundar
  if (p_key is null or p_status = 'rate_limited')
     and (select count(*) from (select 1 from erp.export_log l where l.key_id is not distinct from p_key and l.called_at > now() - interval '1 minute'
                                  and (p_key is null or l.status = 'rate_limited') limit 60) x) >= 60 then return; end if;
  insert into erp.export_log (key_id, endpoint, entity, company_id, rows, status) values (p_key, p_endpoint, left(p_entity, 60), p_company, coalesce(p_rows, 0), p_status);
end $function$
;
