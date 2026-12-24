-- =====================================================================
-- erp.flash_default_date · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.flash_default_date(p_company uuid)
 RETURNS date
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select coalesce((select case c.case_key when 'salsas_laurisilva' then date '2027-03-15' when 'tajinaste_rojo' then date '2026-08-15' when 'cardon_azul' then date '2026-07-15'
                               when 'malpais_cosmetica' then date '2026-11-15' when 'mareta_alta' then date '2026-02-15' when 'jable_oscuro' then date '2026-09-15' end
                   from erp.companies c where c.id = p_company), current_date);
$function$
;
