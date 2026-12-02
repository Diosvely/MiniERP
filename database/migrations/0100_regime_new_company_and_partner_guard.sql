-- =====================================================================
-- 0100 · v0.60.11 · La sociedad nueva eleva al año su cifra, el tercero es de su empresa y textos de norma
-- ---------------------------------------------------------------------
-- Aprobado por Diosvely (27-11-2026). Fichas de Control · norma (AF-33, AF-38, AF-40) y Control · seguridad (SEG-27,
-- SEG-32).
-- 1. AF-33. Sin ejercicio anterior, la sociedad nueva usa la cifra de negocios de su primer período (art. 101.2 LIS,
--    1.ª frase) y, si ese período dura menos de un año, la cifra se eleva al año (2.ª frase): cifra × 365 / días. Hasta
--    la v0.60.10 solo se elevaba la del año anterior (AF-27). Fuente: AEAT, Manual de Sociedades 2025, «Ámbito de
--    aplicación» de la reducida dimensión (actualizado el 02-06-2026).
-- 2. SEG-32. Un comienzo del período impositivo guardado fuera de su ejercicio ya no da días negativos ni divide por
--    cero: se ignora y se cuenta el ejercicio entero.
-- 3. SEG-27. Una factura, un pago, un deterioro o una baja de un cliente solo puede llevar un tercero de su misma
--    empresa. Las funciones ya lo comprobaban y la API no deja escribir esas tablas directamente; esto lo asegura en la
--    base de datos también para lo que escriban las funciones (las líneas de asiento ya lo tenían desde la 0094).
-- 4. AF-38. VAT0 es la exención de las operaciones interiores (art. 20 LIVA): las no sujetas tienen su código
--    (VAT_NS) y las exportaciones y entregas a la UE, los suyos (VAT_EXP, VAT_EU). Solo cambia el texto.
-- 5. AF-40. Los tipos del Impuesto sobre Sociedades de 2026 (0057: 25 % general, 23 % reducida dimensión, 19/21 %
--    microempresa, 15 % nueva creación) coinciden con la AEAT (Manual de Sociedades 2025; DT 44.ª LIS): validados. No
--    cambia ninguna cifra.
-- Pruebas: fase 52 (AF-33 y SEG-32), fase 80 (SEG-27) y fase 5 (texto de VAT0).
-- =====================================================================

-- ---------- 1 y 2. Sugerencia del régimen ----------
create or replace function erp.corporate_tax_regime_hint(p_company uuid, p_year integer)
 returns jsonb
 language plpgsql
 stable
 set jit to 'off'
as $function$
declare v_fy erp.fiscal_years; v_basis_fy erp.fiscal_years; v_basis numeric; v_by int; v_start date; v_days int;
        v_annual boolean := false;
begin
  if not erp.can_read(p_company) then raise exception 'Not allowed to read this company'; end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if not found then raise exception 'No fiscal year % in this company', p_year; end if;
  -- La cifra del año anterior; sin año anterior (sociedad nueva), la de su primer período (art. 101.2 LIS)
  select * into v_basis_fy from erp.fiscal_years where company_id = p_company and year = p_year - 1;
  if not found then v_basis_fy := v_fy; end if;
  v_basis := erp.net_turnover(p_company, v_basis_fy.id); v_by := v_basis_fy.year;
  -- El período impositivo de ese año, si se guardó uno más corto (v0.60.9, AF-27); si está fuera del ejercicio, se
  -- ignora (v0.60.11, SEG-32)
  select r.period_start into v_start from erp.corporate_tax_returns r
  where r.company_id = p_company and r.fiscal_year_id = v_basis_fy.id and r.period_start is not null
  order by r.created_at desc limit 1;
  if v_start is not null and (v_start < v_basis_fy.starting_date or v_start > v_basis_fy.ending_date) then
    v_start := null;
  end if;
  v_days := least((v_basis_fy.ending_date - coalesce(v_start, v_basis_fy.starting_date)) + 1, 365);
  -- Menos de un año: se eleva al año (art. 101.2 LIS, 2.ª frase; v0.60.11, AF-33, también para la sociedad nueva)
  if v_days < 365 and v_basis <> 0 then
    v_basis := round(v_basis * 365 / v_days, 2);
    v_annual := true;
  end if;
  return jsonb_build_object('turnover', v_basis, 'basis_year', v_by, 'basis_days', v_days, 'annualized', v_annual,
    'suggested', case when v_basis < 1000000 then 'micro' when v_basis < 10000000 then 'erd' else 'general' end,
    'is_erd', v_basis < 10000000, 'is_micro', v_basis < 1000000);
end $function$;

-- ---------- 3. SEG-27 · el tercero, de la misma empresa ----------
create or replace function erp.tg_partner_same_company()
returns trigger language plpgsql set jit = off as $$
begin
  if new.partner_id is not null and not exists (select 1 from erp.business_partners b
                                                where b.id = new.partner_id and b.company_id = new.company_id) then
    raise exception 'The partner does not belong to this company';
  end if;
  return new;
end $$;
revoke execute on function erp.tg_partner_same_company() from anon, public, authenticated;

do $$
declare t text;
begin
  foreach t in array array['invoices', 'payments', 'receivable_impairments', 'receivable_writeoffs'] loop
    execute format('drop trigger if exists partner_same_company on erp.%I', t);
    execute format('create trigger partner_same_company before insert or update of partner_id, company_id on erp.%I
                    for each row execute function erp.tg_partner_same_company()', t);
  end loop;
end $$;

-- ---------- 4. AF-38 · VAT0 ----------
update erp.tax_codes
set description = 'Operaciones exentas (art. 20 LIVA)', description_en = 'Exempt transactions (art. 20 VAT Act)'
where code = 'VAT0';
