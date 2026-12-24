-- =====================================================================
-- erp.flash_rows · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.flash_rows(p_company uuid, p_engine text, p_date date, d date, f date, s numeric)
 RETURNS TABLE(kind text, metric text, item text, label text, label_en text, sort integer, direction text, mode text, unit text, plan numeric, actual numeric, forecast numeric, data_date date, basis text, causes jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
begin
  if p_engine = 'factory' then return query select * from erp.flash_factory(p_company, p_date, d, f, s); return;
  elsif p_engine = 'retail' then return query select * from erp.flash_retail(p_company, p_date, d, f, s);
  elsif p_engine = 'online' then return query select * from erp.flash_online(p_company, p_date, d, f, s);
  elsif p_engine = 'hotel' then return query select * from erp.flash_hotel(p_company, p_date, d, f, s);
  elsif p_engine = 'services' then return query select * from erp.flash_services(p_company, p_date, d, f, s);
  else return query select * from erp.flash_construction(p_company, p_date, d, f, s); end if;
  return query select 'margin', 'fixed', l.label, l.label, l.label_en, 1000 + l.sort, 'down', null::text, 'eur', l.amount, null::numeric, l.amount, null::date, 'plan', null::jsonb
    from erp.flash_model_lines(p_company, extract(year from f)::int, extract(month from f)::int) l
    where l.section = 'fixed' and not (p_engine = 'online' and l.label ~* 'publicidad');
end $function$
;
