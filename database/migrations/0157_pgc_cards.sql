-- =====================================================================
-- 0157 · v1.21.2 · LAS FICHAS DEL PGC: lo que confirmó el contraste de la segunda auditoría externa (ADR 0133)
-- ---------------------------------------------------------------------
--   1. Provisiones: una cuenta solo se reutiliza si es de ese tipo de provisión. Antes se miraba solo el número, así que una
--      provisión nueva podía acabar en una 5292…2 o una 7952…2 creada para otra cosa.
--   2. Fichas del plan contable: 29 textos corregidos con la norma y dos fichas nuevas, la 4109 y la 4309. Siguen pendientes de validar.
--   3. Lopi: si una cuenta no tiene ficha propia, la fuente dice de qué ficha sale el texto.
--   4. Glosario: la periodicidad del IVA y del IGIC, y el modelo 347.
-- Cambia lo que lee Lopi: su examen empieza de cero (erp-lopi-bateria-4). Va después de la 0156. Pruebas: fase 139. Re-ejecutable.
-- =====================================================================

-- ---------- 1. Provisiones ----------
-- Vale la primera subcuenta con el nombre oficial o ya usada por provisiones del mismo tipo, siempre que no la use otro tipo.
-- Una cuenta con otro nombre y sin provisiones no se toca: se crea la siguiente libre.
create or replace function erp.provision_subaccount(p_company uuid, p_prefix text, p_name text)
returns uuid language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_kind   text := case when p_prefix in ('141', '5291', '7951') then 'taxes' when p_prefix in ('142', '5292', '7952') then 'liabilities' else 'commercial' end;
  v_digits int := (select posting_account_digits from erp.companies where id = p_company);
  v_no text; v erp.gl_accounts;
begin
  for n in 1 .. power(10, least(v_digits - length(p_prefix), 4))::int - 1 loop
    v_no := rpad(p_prefix, v_digits - length(n::text), '0') || n;
    select * into v from erp.gl_accounts where company_id = p_company and account_no = v_no;
    if not found then return erp.create_posting_account(p_company, v_no, p_name); end if;
    if not exists (select 1 from erp.provisions p where p.company_id = p_company and p.kind <> v_kind and v.id in (p.provision_account_id, p.excess_account_id))
       and (v.name = p_name or exists (select 1 from erp.provisions p where p.company_id = p_company and p.kind = v_kind and v.id in (p.provision_account_id, p.excess_account_id))) then
      return v.id;
    end if;
  end loop;
  raise exception 'No free account % for provisions', p_prefix;
end $$;
comment on function erp.provision_subaccount(uuid, text, text) is 'Posting account of a provision: reuses only accounts of the same kind of provision, otherwise creates the next free one (ADR 0133)';
revoke execute on function erp.provision_subaccount(uuid, text, text) from anon, public, authenticated;

-- ---------- 2. Fichas del plan contable ----------
update erp.pgc_cards set warning = 'Mientras no llegue al 20 % del capital, solo puede usarse para compensar pérdidas si no hay otras reservas disponibles. Una SL con menos de 3.000 € de capital guarda más: al menos el 20 % del beneficio, hasta que el capital y la reserva sumen 3.000 €.',
  example_text = 'Beneficio de 80.000 €. La junta destina el 10 % (8.000 €) a reserva legal y el resto a voluntarias. El capital pasa de 3.000 € y la reserva aún no llega al 20 %.'
where code = '112';
update erp.pgc_cards set credits = '["Al recibir el inmovilizado."]'::jsonb,
  warning = 'La compra de inmovilizado no va a la 400: esa es para las existencias y los servicios que se usan en el proceso productivo.'
where code = '173';
update erp.pgc_cards set usage = 'Construcciones: edificios en general (naves, oficinas, locales) cualquiera que sea su destino dentro de la actividad de la empresa.',
  warning = 'El terreno va aparte, en la 210, porque no se amortiza. Un edificio que se tiene para alquilarlo o para ganar con su venta es una inversión inmobiliaria: va a la 221.'
where code = '211';
update erp.pgc_cards set usage = 'Proveedores: deudas con quienes suministran mercaderías y demás existencias, y con quienes prestan servicios que se usan en el proceso productivo (por ejemplo, un taller que hace una fase de la fabricación). Una subcuenta por proveedor.',
  credits = '["Al recibir la compra, por el total con IGIC."]'::jsonb,
  warning = 'Los demás servicios (asesoría, luz, alquiler) van a la 410, y el inmovilizado, a la 523 o la 173. Si al cierre ha llegado la mercancía y no la factura, va a la 4009.'
where code = '400';
update erp.pgc_cards set debits = '["Al pagar el anticipo, por la base. Su IGIC va a la 472."]'::jsonb,
  credits = '["Al recibir la compra, descontando el anticipo."]'::jsonb,
  warning = 'Si la compra lleva IGIC, el anticipo también: el impuesto nace al pagarlo, por lo pagado. Para deducirlo hace falta la factura del anticipo. Una fianza que se va a devolver no es un anticipo.'
where code = '407';
update erp.pgc_cards set usage = 'Acreedores por prestaciones de servicios: deudas con quienes nos prestan servicios que no son del proceso productivo (luz, asesoría, reparaciones, alquiler). Una subcuenta por acreedor.',
  credits = '["Al recibir el servicio, por el total menos las retenciones."]'::jsonb,
  warning = 'Un servicio que es parte de la producción va a la 400. Si al cierre falta la factura, va a la 4109. Nombra cada subcuenta por el tercero ("Eléctrica del Sur"), nunca por la categoría ("Suministros").'
where code = '410';
update erp.pgc_cards set debits = '["Al vender: cuando se entrega el bien o se presta el servicio, por el total con IGIC."]'::jsonb,
  warning = 'El IGIC nace con la entrega del bien o con la prestación del servicio, no con la factura. Si el cliente paga antes, nace al cobrar ese anticipo (438). Si al cierre la venta está hecha y falta la factura, va a la 4309.'
where code = '430';
update erp.pgc_cards set example_text = 'Un cliente que debe 5.350 € (5.000 € + 350 € de IGIC) entra en concurso: se traspasa todo y se deteriora la base. Los 350 € quedan fuera solo si se recuperan de Hacienda modificando la factura, con las condiciones y los plazos que pide la ley.'
where code = '436';
update erp.pgc_cards set debits = '["Al entregar el bien o prestar el servicio, descontando el anticipo en la factura final."]'::jsonb,
  credits = '["Al cobrar el anticipo, por la base. Su IGIC va a la 477."]'::jsonb,
  warning = 'Si la venta lleva IGIC, el anticipo también: el impuesto nace al cobrarlo, por lo cobrado. Una fianza que se va a devolver no es un anticipo.'
where code = '438';
update erp.pgc_cards set credits = '["Al vender: con la entrega del bien o la prestación del servicio.", "Al cobrar un anticipo de una venta que lleva IGIC."]'::jsonb,
  warning = 'El periodo lo decide la fecha de la operación, no la de la factura. Este ERP usa la fecha contable de la factura: si caen en periodos distintos, compruébalo.'
where code = '477';
update erp.pgc_cards set usage = 'Deudas a corto plazo con entidades de crédito: préstamos y créditos bancarios que vencen en un año o menos, incluida la parte a corto de los préstamos a largo.'
where code = '520';
update erp.pgc_cards set usage = 'Proveedores de inmovilizado a corto plazo: deudas por la compra de inmovilizado que vencen en un año o menos.',
  credits = '["Al recibir el bien."]'::jsonb,
  warning = 'No es la 400: esa es para las existencias y los servicios que se usan en el proceso productivo.'
where code = '523';
update erp.pgc_cards set debits = '["Al recibir la mercancía, por la base: precio − descuentos comerciales en factura + transporte y otros gastos hasta tenerla lista para vender."]'::jsonb,
  warning = 'Sin IGIC: el impuesto deducible no es coste. El descuento en factura no tiene cuenta propia: reduce la compra. El transporte de la compra suma aquí, lo facture el proveedor u otra empresa.'
where code = '600';
update erp.pgc_cards set debits = '["Al recibir los materiales, por la base."]'::jsonb
where code = '601';
update erp.pgc_cards set example_text = 'Cancelamos una deuda de 9.255,50 € con un descuento del 2 % sobre la base de 8.650 €: pagamos 9.070,39 € por el banco.'
where code = '606';
update erp.pgc_cards set debits = '["Al recibir el servicio, por la base."]'::jsonb
where code = '622';
update erp.pgc_cards set debits = '["Al recibir el servicio, por la base."]'::jsonb
where code = '623';
update erp.pgc_cards set debits = '["Al recibir el servicio de transporte, por la base."]'::jsonb,
  warning = 'Decide para qué es el transporte, no quién lo factura: si trae la mercancía comprada, suma a la compra (600); si lleva la venta al cliente, va aquí.'
where code = '624';
update erp.pgc_cards set warning = 'Los intereses no van aquí: van a la 662. Muchas operaciones financieras están exentas de IGIC, pero no todas: la gestión de cobro de recibos y efectos lleva impuesto. Mira qué servicio se cobra.'
where code = '626';
update erp.pgc_cards set debits = '["Al consumir el suministro, por la base."]'::jsonb
where code = '628';
update erp.pgc_cards set debits = '["Al recibir el servicio, por la base."]'::jsonb
where code = '629';
update erp.pgc_cards set warning = 'Se amortiza desde que el bien está en condiciones de funcionar, aunque aún no se use, en proporción al tiempo.'
where code = '681';
update erp.pgc_cards set credits = '["Al entregar la mercancía, por la base: precio − descuentos comerciales en factura."]'::jsonb
where code = '700';
update erp.pgc_cards set credits = '["Al prestar el servicio, por la base."]'::jsonb,
  warning = 'El ingreso es del periodo en que se presta el servicio, aunque se facture después.'
where code = '705';
update erp.pgc_cards set usage = 'Hacienda Pública, deudora por IVA (en Canarias, por IGIC): el saldo a favor de la empresa cuando el impuesto soportado deducible supera al repercutido.',
  warning = 'El impuesto soportado que no se puede deducir no entra aquí: es más coste de la compra o más gasto.'
where code = '4700';
update erp.pgc_cards set usage = 'Hacienda Pública, acreedora por IVA (en Canarias, por IGIC): el impuesto que hay que ingresar tras la liquidación. Es el repercutido menos el soportado deducible y menos lo que quede por compensar de periodos anteriores.',
  debits = '["Al pagar. En una liquidación trimestral, con el modelo 303 del IVA o el modelo 420 del IGIC."]'::jsonb,
  warning = 'El modelo y el plazo dependen del régimen de la empresa: con el suministro inmediato de información (SII), el IGIC se presenta cada mes en el modelo 417.'
where code = '4750';
update erp.pgc_cards set warning = 'Su saldo normal es acreedor: retienes un dinero que no es tuyo y lo debes hasta que lo ingresas. La retención se calcula sobre la base, sin impuesto.'
where code = '4751';
update erp.pgc_cards set warning = 'Es el impuesto corriente (6300) menos las retenciones y los pagos a cuenta (473).'
where code = '4752';
update erp.pgc_cards set debits = '["Al calcular el impuesto: (resultado contable ± ajustes fiscales − pérdidas compensadas de otros años) × tipo − deducciones y bonificaciones."]'::jsonb,
  warning = 'Las multas no son deducibles: se suman al resultado para calcular la base imponible. Las retenciones y los pagos a cuenta no bajan este gasto, solo lo que queda por pagar (4752). Este ERP no calcula las deducciones.'
where code = '6300';
insert into erp.pgc_cards (code, usage, debits, credits, balance, nrv, warning) values
('4109', 'Acreedores por prestaciones de servicios, facturas pendientes de recibir o de formalizar: servicios ya recibidos cuya factura no ha llegado al cierre.', '["Al recibir la factura (contra la 410)."]'::jsonb, '["Al cierre, por el servicio recibido sin factura."]'::jsonb, 'Acreedor. Pasivo corriente.', '[]'::jsonb, 'Va sin IGIC: el impuesto soportado solo se deduce con la factura. Es la misma idea que la 4009, para servicios.'),
('4309', 'Clientes, facturas pendientes de formalizar: ventas ya entregadas o servicios ya prestados que al cierre no se han facturado.', '["Al cierre, por lo vendido o prestado sin facturar (contra la 700 o la 705)."]'::jsonb, '["Al emitir la factura (contra la 430)."]'::jsonb, 'Deudor. Activo corriente.', '[14]'::jsonb, 'No es la 430: aquí todavía no hay factura. Este ERP la apunta sin IGIC. Si la entrega o el servicio ya han terminado, el impuesto ya ha nacido y es de ese periodo, aunque la factura llegue después: compruébalo.')
on conflict (code) do update set usage = excluded.usage, debits = excluded.debits, credits = excluded.credits, balance = excluded.balance, nrv = excluded.nrv, warning = excluded.warning;

-- ---------- 3. Lo que recibe Lopi ----------
CREATE OR REPLACE FUNCTION erp.chat_tool(p_company uuid, p_year integer, p_tool text, p_args jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  a jsonb := coalesce(p_args, '{}'::jsonb);
  en boolean := coalesce(p_args ->> 'idioma', '') = 'en';
  fy record; r jsonb; f jsonb; v_k text; v_d date; v_desde date; v_hasta date; v_cuenta text; v_limite int; v_texto text; v_tipo text;
  v_n int; v_len int; v_unica text; v_prev boolean; v_nota text; v_card erp.pgc_cards%rowtype; v_name text;
begin
  if p_company is null or not coalesce(erp.can_read(p_company), false) or not coalesce(erp.ai_allowed(p_company), false) then
    raise exception 'chat_denied'; end if;
  if p_tool is null or p_tool not in ('contexto', 'explicar_cuenta', 'saldo_cuenta', 'mayor_cuenta', 'estado_financiero', 'ratios', 'flash_del_dia', 'buscar_asientos', 'real_contra_presupuesto', 'impuestos') then
    raise exception 'chat_unknown_tool'; end if;
  if jsonb_typeof(a) <> 'object' then raise exception 'chat_bad_args' using detail = 'args: object'; end if;
  select y.year::int as year, y.starting_date, y.ending_date, y.status into fy from erp.fiscal_years y where y.company_id = p_company and y.year = p_year;
  if fy.year is null then raise exception 'chat_bad_args' using detail = 'ejercicio: ' || coalesce(p_year::text, '—'); end if;

  -- ----- Lo que llega del modelo no es de fiar: se comprueba todo -----
  foreach v_k in array array['fecha', 'desde', 'hasta'] loop
    if nullif(a ->> v_k, '') is not null then
      if a ->> v_k !~ '^\d{4}-\d{2}-\d{2}$' then raise exception 'chat_bad_args' using detail = v_k || ': AAAA-MM-DD'; end if;
      begin v_d := (a ->> v_k)::date;
      exception when others then raise exception 'chat_bad_args' using detail = v_k || ': AAAA-MM-DD'; end;
      if v_d not between fy.starting_date and fy.ending_date then
        raise exception 'chat_bad_args' using detail = format('%s: %s … %s', v_k, fy.starting_date, fy.ending_date); end if;
    end if;
  end loop;
  v_d := nullif(a ->> 'fecha', '')::date; v_desde := nullif(a ->> 'desde', '')::date; v_hasta := nullif(a ->> 'hasta', '')::date;
  if v_desde > v_hasta then raise exception 'chat_bad_args' using detail = 'desde > hasta'; end if;
  if p_tool in ('explicar_cuenta', 'saldo_cuenta', 'mayor_cuenta') then
    v_cuenta := a ->> 'cuenta';
    if coalesce(v_cuenta, '') !~ (case p_tool when 'explicar_cuenta' then '^[0-9]{3,4}$' else '^[0-9]{1,10}$' end) then
      raise exception 'chat_bad_args' using detail = case p_tool when 'explicar_cuenta' then 'cuenta: 3-4 cifras' else 'cuenta: 1-10 cifras' end; end if;
  end if;
  if p_tool in ('mayor_cuenta', 'buscar_asientos') then
    v_n := case p_tool when 'mayor_cuenta' then 30 else 20 end;
    if nullif(a ->> 'limite', '') is null then v_limite := v_n;
    elsif a ->> 'limite' !~ '^[0-9]{1,4}$' or (a ->> 'limite')::int not between 1 and v_n then
      raise exception 'chat_bad_args' using detail = 'limite: 1-' || v_n;
    else v_limite := (a ->> 'limite')::int; end if;
  end if;

  case p_tool
  when 'contexto' then
    select jsonb_build_object('empresa', c.name, 'actividad', c.industry, 'impuesto', case c.tax_territory when 'canary_islands' then 'IGIC' else 'IVA' end,
             'ejercicio', fy.year, 'desde', fy.starting_date, 'hasta', fy.ending_date, 'cerrado', fy.status <> 'open',
             'ultimo_asiento', (select max(e.posting_date) from erp.journal_entries e join erp.fiscal_years y on y.id = e.fiscal_year_id
                                where e.company_id = p_company and y.year = p_year and e.status = 'posted' and e.entry_type = 'normal'),
             'dia_flash', erp.flash_default_date(p_company),
             'ejercicios', (select jsonb_agg(jsonb_build_object('ejercicio', y.year, 'desde', y.starting_date, 'hasta', y.ending_date) order by y.year)
                            from erp.fiscal_years y where y.company_id = p_company),
             'fuente', case when en then 'Company data' else 'Ficha de la empresa' end, 'pantalla', '') into r
    from erp.companies c where c.id = p_company;

  when 'explicar_cuenta' then
    select * into v_card from erp.pgc_cards k where k.code in (v_cuenta, left(v_cuenta, 3)) order by length(k.code) desc limit 1;
    v_name := coalesce(case when en then (select t.name_en from erp.coa_template t where t.account_no = v_cuenta) end,
                       (select g.name from erp.pgc_accounts g where g.account = v_cuenta), (select t.name from erp.coa_template t where t.account_no = v_cuenta));
    if v_name is null and v_card.code is distinct from v_cuenta then raise exception 'chat_bad_args' using detail = 'cuenta: no está en el PGC PYMES'; end if;
    r := jsonb_strip_nulls(jsonb_build_object('cuenta', v_cuenta, 'nombre', v_name,
      'grupo', (select s.grp || ' ' || s.name from erp.pgc_groups s where s.grp = left(v_cuenta, 1)),
      'subgrupo', (select s.subgroup || ' ' || s.name from erp.pgc_subgroups s where s.subgroup = left(v_cuenta, 2)),
      'para_que_sirve', v_card.usage, 'al_debe', v_card.debits, 'al_haber', v_card.credits, 'saldo_normal', v_card.balance, 'ojo', nullif(v_card.warning, ''),
      'en_las_cuentas_anuales', (select jsonb_agg(distinct l) from erp.pgc_accounts g, jsonb_array_elements_text(g.statement_lines) l where g.account like v_cuenta || '%'),
      'validacion', case when v_card.code is not null and not v_card.validated then case when en then 'pending validation' else 'pendiente de validar' end end,
      'fuente', case when en then 'Chart of accounts card ' else 'Ficha del plan contable, cuenta ' end
        || case when v_card.code <> v_cuenta then v_card.code || case when en then ', the general one for ' else ', la general de la ' end else '' end || v_cuenta, 'pantalla', 'pgc/' || v_cuenta));
    -- los números de norma no salen nunca por el chat
    r := regexp_replace(regexp_replace(r::text, '\s*\([^()]*NRV[^()]*\)', '', 'g'), '(la )?NRV\s*\d+\S*', 'el PGC', 'g')::jsonb;

  when 'saldo_cuenta' then
    select count(*), coalesce(jsonb_agg(jsonb_build_object('cuenta', t.account_no, 'nombre', case when en then coalesce(t.name_en, t.name) else t.name end,
             'saldo', abs(t.s), 'lado', case when t.s > 0 then 'deudor' when t.s < 0 then 'acreedor' else 'cero' end) order by abs(t.s) desc, t.account_no) , '[]'::jsonb),
           jsonb_build_object('debe', coalesce(sum(t.total_debit), 0), 'haber', coalesce(sum(t.total_credit), 0),
             'saldo', abs(coalesce(sum(t.s), 0)), 'lado', case when sum(t.s) > 0 then 'deudor' when sum(t.s) < 0 then 'acreedor' else 'cero' end)
             || case when sum(t.debit_balance) > 0 and sum(t.credit_balance) > 0 then
                  jsonb_build_object('suma_saldos_deudores', sum(t.debit_balance), 'suma_saldos_acreedores', sum(t.credit_balance)) else '{}'::jsonb end,
           case when count(*) = 1 then min(t.account_no) end
      into v_n, f, r, v_unica
    from (select b.*, b.debit_balance - b.credit_balance as s from erp.trial_balance(p_company, p_year, null, v_d) b where b.account_no like v_cuenta || '%') t;
    v_name := coalesce((select case when en then coalesce(g.name_en, g.name) else g.name end from erp.gl_accounts g where g.company_id = p_company and g.account_no = v_cuenta),
      case when en then (select t.name_en from erp.coa_template t where t.account_no = v_cuenta) end, (select t.name from erp.coa_template t where t.account_no = v_cuenta),
      (select g.name from erp.pgc_accounts g where g.account = v_cuenta), (select s.name from erp.pgc_subgroups s where s.subgroup = v_cuenta), (select s.name from erp.pgc_groups s where s.grp = v_cuenta));
    v_nota := case when v_n = 0 and v_name is null then case when en then 'This account does not exist in the company. Try fewer digits.' else 'Esa cuenta no existe en la empresa. Prueba con menos cifras.' end
      when v_n = 0 then case when en then 'No entries in this account up to that date.' else 'Esta cuenta no tiene movimientos hasta esa fecha.' end
      when left(v_cuenta, 1) in ('6', '7') and exists (select 1 from erp.journal_entries e join erp.fiscal_years y on y.id = e.fiscal_year_id
             where e.company_id = p_company and y.year = p_year and e.status = 'posted' and e.entry_type = 'closing_pl' and e.posting_date <= coalesce(v_d, fy.ending_date))
        then case when en then 'The year is closed: the closing entry sets income and expenses to zero. For the figure of the year use estado_financiero with tipo pyg, or a date before the closing.'
             else 'El ejercicio está regularizado: el asiento de cierre deja a cero los ingresos y los gastos. Para la cifra del año, usa estado_financiero con tipo pyg o una fecha anterior al cierre.' end end;
    r := jsonb_strip_nulls(jsonb_build_object('cuenta', v_cuenta, 'nombre', v_name, 'hasta', coalesce(v_d, fy.ending_date)) || r || jsonb_build_object(
      'saldo_normal', (select k.balance from erp.pgc_cards k where k.code in (left(v_cuenta, 4), left(v_cuenta, 3)) order by length(k.code) desc limit 1),
      'nota', v_nota, 'cuentas', v_n, 'filas', case when v_unica = v_cuenta then null else f end,
      'fuente', format(case when en then 'Trial balance, account %s, %s' else 'Sumas y saldos, cuenta %s, %s' end, v_cuenta, coalesce(to_char(v_d, 'DD/MM/YYYY'), p_year::text)),
      'pantalla', coalesce('reports/mayor/' || v_unica || '/' || p_year, 'reports')));

  when 'mayor_cuenta' then
    select count(*), case when count(*) = 1 then min(g.account_no) end into v_n, v_unica from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting' and g.account_no like v_cuenta || '%'
      and exists (select 1 from erp.journal_lines l where l.company_id = p_company and l.gl_account_id = g.id);
    if v_n > 40 then raise exception 'chat_bad_args' using detail = 'cuenta: más cifras (hay ' || v_n || ' cuentas)'; end if;
    with m as materialized (
      select g.account_no, g.name, l.posting_date, l.entry_no, l.document_no, l.description, l.debit, l.credit, l.ord
      from erp.gl_accounts g, lateral erp.general_ledger(p_company, p_year, g.account_no, v_hasta) with ordinality l(posting_date, entry_no, document_no, description, debit, credit, running_balance, ord)
      where g.company_id = p_company and g.account_type = 'posting' and g.account_no like v_cuenta || '%'
        and exists (select 1 from erp.journal_lines x where x.company_id = p_company and x.gl_account_id = g.id)),
    p as (select * from m where v_desde is null or m.posting_date >= v_desde),
    u as (select * from p order by p.posting_date desc, p.entry_no desc nulls first, p.account_no, p.ord desc limit v_limite)
    select (select count(*) from p), jsonb_build_object('saldo_inicial', (select coalesce(sum(m.debit - m.credit), 0) from m where m.posting_date < v_desde),
             'debe', (select coalesce(sum(p.debit), 0) from p), 'haber', (select coalesce(sum(p.credit), 0) from p),
             'saldo_final', (select coalesce(sum(m.debit - m.credit), 0) from m)),
           coalesce((select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('fecha', u.posting_date, 'asiento', u.entry_no, 'cuenta', nullif(u.account_no, v_cuenta), 'documento', nullif(u.document_no, ''),
             'concepto', left(u.description, 120), 'debe', nullif(u.debit, 0), 'haber', nullif(u.credit, 0))) order by u.posting_date desc, u.entry_no desc nulls first, u.account_no, u.ord desc) from u), '[]'::jsonb)
      into v_n, r, f;
    v_nota := case when exists (select 1 from erp.journal_entries e join erp.fiscal_years y on y.id = e.fiscal_year_id
             where e.company_id = p_company and y.year = p_year and e.status = 'posted' and e.entry_type in ('closing', 'closing_pl') and e.posting_date <= coalesce(v_hasta, fy.ending_date))
      then case when en then 'It includes the year-end closing entries, which leave accounts at zero.' else 'Incluye los asientos de cierre del ejercicio, que dejan las cuentas a cero.' end end;
    r := jsonb_strip_nulls(jsonb_build_object('cuenta', v_cuenta, 'nombre', coalesce((select g.name from erp.gl_accounts g where g.company_id = p_company and g.account_no = v_cuenta),
        (select t.name from erp.coa_template t where t.account_no = v_cuenta), (select g.name from erp.pgc_accounts g where g.account = v_cuenta)),
      'desde', coalesce(v_desde, fy.starting_date), 'hasta', coalesce(v_hasta, fy.ending_date)) || r || jsonb_build_object(
      'saldos', case when en then 'positive = debit, negative = credit' else 'positivo = deudor, negativo = acreedor' end, 'movimientos', v_n, 'orden', case when en then 'newest first' else 'del más nuevo al más antiguo' end,
      'nota', v_nota, 'filas', f, 'truncated', case when v_n > jsonb_array_length(f) then true end,
      'fuente', format(case when en then 'General ledger, account %s, %s' else 'Libro mayor, cuenta %s, %s' end, v_cuenta, p_year),
      'pantalla', coalesce('reports/mayor/' || v_unica || '/' || p_year, 'reports')));

  when 'estado_financiero' then
    v_tipo := a ->> 'tipo';
    if v_tipo is null or v_tipo not in ('balance', 'pyg') then raise exception 'chat_bad_args' using detail = 'tipo: balance, pyg'; end if;
    v_prev := exists (select 1 from erp.fiscal_years y where y.company_id = p_company and y.year = p_year - 1);
    -- si hubiera más de 40 líneas, primero se quitan las de más detalle
    with s as (select x.*, row_number() over (order by x.level, x.sort) as orden from erp.financial_statement(p_company, p_year, v_tipo, v_d) x
               where x.amount <> 0 or (v_prev and coalesce(x.amount_prev, 0) <> 0))
    select (select count(*) from s), coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('linea', case when en then coalesce(s.label_en, s.label) else s.label end, 'nivel', s.level,
             'importe', s.amount, 'anterior', case when v_prev then s.amount_prev end)) order by s.sort), '[]'::jsonb) into v_n, f
    from s where s.orden <= 40;
    r := jsonb_strip_nulls(jsonb_build_object('estado', v_tipo, 'ejercicio', p_year, 'hasta', coalesce(v_d, fy.ending_date), 'modelo', 'PYMES',
      'ejercicio_anterior', case when v_prev then p_year - 1 end,
      'nota', case when not v_prev then case when en then 'There is no previous year in this company.' else 'Esta empresa no tiene ejercicio anterior.' end end,
      'filas', f, 'truncated', case when v_n > 40 then true end,
      'fuente', case v_tipo when 'balance' then case when en then 'Balance sheet, ' else 'Balance de situación, ' end else case when en then 'Income statement, ' else 'Cuenta de resultados, ' end end
        || coalesce(to_char(v_d, 'DD/MM/YYYY'), p_year::text),
      'pantalla', v_tipo || '/' || coalesce(v_d::text, p_year::text)));

  when 'ratios' then
    v_prev := exists (select 1 from erp.fiscal_years y where y.company_id = p_company and y.year = p_year - 1);
    select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('ratio', case when en then x.label_en else x.label end, 'valor', erp.ai_ratio_value(x.value, x.unit),
             'unidad', case x.unit when 'pct' then '%' when 'eur' then '€' when 'days' then case when en then 'days' else 'días' end end,
             'anterior', case when v_prev then erp.ai_ratio_value(x.value_prev, x.unit) end, 'formula', case when en then x.formula_en else x.formula end,
             'numerador', case when x.unit <> 'days' and x.den is not null then x.num end, 'denominador', case when x.unit <> 'days' then x.den end,   -- en días el numerador lleva ya × 365
             'minimo', erp.ai_ratio_value(x.ref_min, x.unit), 'maximo', erp.ai_ratio_value(x.ref_max, x.unit),
             'estado', case x.status when 'ok' then case when en then 'in range' else 'en zona' end when 'low' then case when en then 'low' else 'bajo' end when 'high' then case when en then 'high' else 'alto' end end)) order by x.sort), '[]'::jsonb)
      into f from erp.financial_ratios(p_company, p_year) x;
    r := jsonb_strip_nulls(jsonb_build_object('ejercicio', p_year, 'nota', case when en then 'minimo and maximo are a general guide, not a rule.' else 'minimo y maximo son una guía general, no una norma.' end, 'filas', f,
      'fuente', 'Ratios, ' || p_year, 'pantalla', 'ratios/' || p_year));

  when 'flash_del_dia' then
    v_d := coalesce(v_d, erp.flash_default_date(p_company));
    begin
      f := erp.daily_flash(p_company, v_d);
      v_nota := null;
    exception when raise_exception then f := null; v_nota := sqlerrm; end;   -- sin plan o sin días de trabajo: se dice, no falla
    if f is null or jsonb_typeof(f -> 'metrics') is distinct from 'array' then
      r := jsonb_build_object('fecha', v_d, 'sin_datos', true, 'motivo', coalesce(v_nota, case when en then 'There is no daily plan.' else 'No hay plan diario.' end));
    else
      r := erp.flash_cascade(p_company, v_d);
      select jsonb_build_object('fecha', v_d, 'datos_hasta', f -> 'data_date', 'dias_hechos', f #> '{days,done}', 'dias_que_quedan', f #> '{days,left}',
               'como_leerlo', case when en then 'avance = % of the plan to date; causes in euros' else 'avance = % del plan hasta ayer (o del mes, si no hay ritmo); causas en euros' end,
               'filas', coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
                 'medida', case when en then m.v ->> 'label_en' else case m.v ->> 'metric' when 'boxes' then 'Cajas de ' when 'sales' then 'Ventas de ' when 'shrinkage' then 'Mermas de ' when 'orders' then 'Pedidos: '
                             when 'return_rate' then 'Devoluciones: ' when 'grade_hours' then 'Horas: ' when 'realization' then 'Cobrado sobre la tarifa: ' when 'expected_cost' then 'Coste previsto: '
                             when 'incurred' then 'Gastado hasta ahora: ' else '' end || (m.v ->> 'label') end,
                 'unidad', case m.v ->> 'unit' when 'box' then 'cajas' when 'night' then 'noches' when 'order' then 'pedidos' when 'ticket' then 'tiques' when 'unit' then 'uds.' when 'pct' then '%'
                             when 'eur' then '€' when 'eur_unit' then '€' else m.v ->> 'unit' end,
                 'semaforo', case m.v ->> 'light' when 'red' then 'rojo' when 'amber' then 'ámbar' when 'green' then 'verde' else 'sin datos' end,
                 'es_coste', case when m.v ->> 'direction' = 'down' then true end,
                 'plan_mes', round((m.v ->> 'plan')::numeric, 2), 'real', round((m.v ->> 'actual')::numeric, 2), 'plan_hasta_ayer', m.v #> '{pace,to_date}', 'avance', m.v -> 'ratio',
                 'ritmo_al_dia', m.v #> '{pace,pace}', 'necesario_al_dia', m.v #> '{pace,needed}', 'fin_de_mes_a_este_ritmo', m.v #> '{pace,at_pace}',
                 'causas', (select jsonb_agg(jsonb_build_object('causa', case k.v ->> 'cause' when 'volume' then 'volumen' when 'sale_price' then 'precio de venta' when 'productivity' then 'productividad'
                                when 'rate' then 'tarifa' when 'quantity' then 'cantidad' when 'price' then 'precio' when 'spending' then 'gasto' when 'spent' then 'gastado' when 'committed' then 'comprometido'
                                when 'month_plan' then 'plan del mes' when 'tickets' then 'número de tiques' when 'ticket_value' then 'tique medio' when 'discount' then 'descuento' when 'revision' then 'revisión del coste'
                                when 'rhythm' then 'ritmo de la obra' when 'customer' then 'cliente' else k.v ->> 'cause' end, 'euros', k.v -> 'amount') order by k.n)
                            from jsonb_array_elements(r -> 'metrics') c, jsonb_array_elements(c -> 'causes') with ordinality k(v, n)
                            where c ->> 'metric' = m.v ->> 'metric' and c ->> 'item' = m.v ->> 'item' and (k.v ->> 'amount')::numeric <> 0 and m.v ->> 'light' in ('red', 'amber') and k.n <= 5))) order by m.n), '[]'::jsonb)) into r
      from jsonb_array_elements(f -> 'metrics') with ordinality m(v, n);
    end if;
    r := r || jsonb_build_object('fuente', case when en then 'Today, ' else 'Hoy (flash), ' end || to_char(v_d, 'DD/MM/YYYY'), 'pantalla', 'today/' || v_d);

  when 'real_contra_presupuesto' then   -- v1.16.0 · ADR 0128
    if nullif(a ->> 'mes', '') is not null then
      if a ->> 'mes' !~ '^\d{4}-(0[1-9]|1[0-2])$' then raise exception 'chat_bad_args' using detail = 'mes: AAAA-MM'; end if;
      v_d := (a ->> 'mes' || '-01')::date;
      if v_d not between date_trunc('month', fy.starting_date)::date and fy.ending_date then
        raise exception 'chat_bad_args' using detail = format('mes: %s … %s', to_char(fy.starting_date, 'YYYY-MM'), to_char(fy.ending_date, 'YYYY-MM')); end if;
    else
      -- sin mes, el que abre la pantalla; si es de otro ejercicio, el último del que se pide
      v_d := erp.usali_month(p_company, null);
      if v_d not between date_trunc('month', fy.starting_date)::date and fy.ending_date then v_d := date_trunc('month', fy.ending_date)::date; end if;
    end if;
    v_tipo := coalesce(nullif(a ->> 'periodo', ''), 'mes');
    if v_tipo not in ('mes', 'acumulado') then raise exception 'chat_bad_args' using detail = 'periodo: mes, acumulado'; end if;
    r := erp.chat_departments(p_company, v_d, v_tipo = 'acumulado', en);

  when 'buscar_asientos' then
    v_texto := btrim(coalesce(a ->> 'texto', ''));
    if length(v_texto) not between 2 and 60 then raise exception 'chat_bad_args' using detail = 'texto: 2-60'; end if;
    -- sin distinguir tildes ni mayúsculas; «%» y «_» son letras normales
    v_k := '%' || replace(replace(replace(translate(lower(v_texto), 'áéíóúü', 'aeiouu'), '\', '\\'), '%', '\%'), '_', '\_') || '%';
    -- da lo mismo que entries_list (lo comprueba la fase 133), pero primero filtra y solo suma las líneas de lo que enseña: con 43.000
    -- asientos, entries_list entera tarda casi 4 segundos
    with e as materialized (select j.id, j.entry_no, j.posting_date, j.description, j.document_no from erp.journal_entries j
      where j.company_id = p_company and j.status = 'posted' and j.posting_date between coalesce(v_desde, fy.starting_date) and coalesce(v_hasta, fy.ending_date)
        and translate(lower(coalesce(j.description, '') || ' ' || coalesce(j.document_no, '')), 'áéíóúü', 'aeiouu') like v_k)
    select (select count(*) from e), coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('asiento', u.entry_no, 'fecha', u.posting_date, 'concepto', left(u.description, 140), 'documento', nullif(u.document_no, ''),
             'importe', (select sum(l.debit) from erp.journal_lines l where l.entry_id = u.id))) order by u.posting_date desc, u.entry_no desc), '[]'::jsonb) into v_n, f
    from (select * from e order by e.posting_date desc, e.entry_no desc limit v_limite) u;
    r := jsonb_strip_nulls(jsonb_build_object('texto', v_texto, 'desde', coalesce(v_desde, fy.starting_date), 'hasta', coalesce(v_hasta, fy.ending_date), 'encontrados', v_n, 'filas', f,
      'truncated', case when v_n > jsonb_array_length(f) then true end,
      'fuente', case when en then 'Journal entries, ' else 'Asientos, ' end || p_year, 'pantalla', 'entries'));
  when 'impuestos' then
    -- sin fecha, el último día con asientos y no el fin del ejercicio: si el año va por la mitad, lo que aún está en plazo saldría vencido
    v_d := coalesce(v_d, (select max(e.posting_date) from erp.journal_entries e join erp.fiscal_years y on y.id = e.fiscal_year_id
                          where e.company_id = p_company and y.year = p_year and e.status = 'posted'), fy.starting_date);
    r := erp.chat_taxes(p_company, p_year, v_d, en);
  end case;

  -- ----- Lo que no cabe se recorta por el final, y se dice -----
  if jsonb_typeof(r -> 'filas') = 'array' then
    v_len := length((r - 'filas')::text) + 30;
    select coalesce(jsonb_agg(x.v order by x.n), '[]'::jsonb) into f
    from (select t.v, t.n, sum(length(t.v::text) + 2) over (order by t.n) as acumulado from jsonb_array_elements(r -> 'filas') with ordinality t(v, n)) x
    where x.n <= 40 and x.acumulado <= 6000 - v_len;
    if jsonb_array_length(f) < jsonb_array_length(r -> 'filas') then r := r || jsonb_build_object('truncated', true); end if;
    r := jsonb_set(r, '{filas}', f);
  end if;
  return r;
end $function$;

-- ---------- 4. Glosario ----------
insert into erp.concepts (key, sort, term, definition, example, term_en, definition_en, example_en, bc, sap, pgc) values
('settlement', 310, 'Liquidación de IVA / IGIC', 'Repercutido menos soportado deducible, cada trimestre o cada mes. La periodicidad depende del régimen y de la situación censal: en el IVA van por meses, entre otras, las empresas con más de 6.010.121,04 € de operaciones al año y las del registro de devolución mensual. Si sale positivo, se paga; si es negativo, se compensa o se pide la devolución en la última del año.', 'Si es trimestral: modelo 303 (IVA) o 420 (IGIC). Con el suministro inmediato de información (SII), el IGIC se presenta cada mes en el modelo 417.', 'VAT / IGIC settlement', 'Output tax minus deductible input tax, every quarter or every month. How often depends on the scheme and the tax registration: for VAT, companies with over €6,010,121.04 of transactions a year and those in the monthly refund register, among others, file monthly. If positive it is paid; if negative it is carried forward or refunded in the last one of the year.', 'If quarterly: form 303 (VAT) or 420 (IGIC). Under immediate supply of information (SII), IGIC is filed every month on form 417.', 'Calc. and Post VAT Settlement', 'RFUMSV00', '{4700,4750}'),
('thirdPartyReturn', 520, 'Modelo 347 (operaciones con terceros)', 'Declaración anual de los clientes y proveedores con los que se han superado 3.005,06 € en el año, IVA o IGIC incluido, por trimestres. Hacienda la cruza con el 347 del otro: una diferencia puede motivar una comprobación. No incluye lo que ya va en otros modelos (349, retenciones). En Canarias existe además el modelo 415, del IGIC: este ERP no lo prepara.', 'Cliente con 2.420 en el 1T y 1.210 en el 3T: total 3.630 > 3.005,06 → se declara con la clave B.', 'Form 347 (third-party operations)', 'Annual return listing customers and suppliers with more than €3,005.06 in the year, VAT or IGIC included, by quarter. The tax agency cross-checks it with the other party''s 347: a mismatch may lead to a review. It excludes what other returns already cover (349, withholdings). The Canary Islands also have form 415, for IGIC: this ERP does not prepare it.', 'Customer with 2,420 in Q1 and 1,210 in Q3: total 3,630 > 3,005.06 → declared with key B.', 'Third-party annual return (form 347)', 'Annual return of transactions with third parties', '{400,410,430,440}')
on conflict (key) do update set sort = excluded.sort, term = excluded.term, definition = excluded.definition, example = excluded.example, term_en = excluded.term_en, definition_en = excluded.definition_en, example_en = excluded.example_en, bc = excluded.bc, sap = excluded.sap, pgc = excluded.pgc;
