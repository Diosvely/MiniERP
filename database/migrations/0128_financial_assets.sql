-- =====================================================================
-- 0128 · v0.89.0 · FINANCIERA I: instrumentos financieros de activo (plan PYMES) (ADR 0100)
-- ---------------------------------------------------------------------
-- Diseño v0.89.0 (20-12-2026). Criterios de Control (AF-124): el laboratorio sigue el PGC de PYMES (NRV 8.ª, tras el
-- RD 1/2021), que tiene TRES categorías de activos financieros:
--   · mantenidos para negociar (trading) · a valor razonable; los cambios, a la PyG (763 / 663); los costes de
--     transacción de la compra, a la PyG (669) (2.2.1);
--   · coste amortizado (amortized_cost) · valores de deuda que se guardan hasta el vencimiento; intereses por el tipo de
--     interés efectivo (TIE). Criterio del ERP: los costes de transacción se suman al valor inicial (2.1.1 permite
--     llevarlos a la PyG);
--   · coste (cost) · instrumentos de patrimonio que no cotizan; a coste menos deterioro (2.3.3).
-- La categoría de valor razonable con cambios en el patrimonio neto (cuenta 133) es del plan normal: solo sale como nota.
-- Reglas:
--   · la categoría se elige al comprar y NO se cambia después (un trigger lo impide);
--   · TIE: el tipo que iguala el valor inicial con los cobros futuros (cupones anuales y el nominal al vencimiento).
--     Periodos de menos de un año: interés = valor en libros × ((1 + TIE)^(meses / 12) − 1), con meses enteros: criterio
--     del ERP, años de 12 meses iguales (del 01-07 al 31-12 es medio año exacto). El cupón devengado y no vencido va a la
--     546; el resto del interés, a la propia inversión;
--   · la tabla del TIE redondea el valor de cada año a céntimos y el interés es la diferencia (valor final − valor
--     inicial + cobro): así la tabla cierra en 0,00 sin ajustar el último año;
--   · dividendos: cuando se declara el derecho. Si salen de beneficios ANTERIORES a la compra, son devolver parte de lo
--     pagado: se restan de la inversión y no son ingreso (apartado 3). Retención del 19 % a la 473;
--   · cierre: intereses (coste amortizado), valor razonable (negociar), deterioro (coste: valor en libros − importe
--     recuperable, 696 contra la 2960; coste amortizado: frente a los flujos esperados descontados al TIE original, 696
--     contra la 2970). La reversión del deterioro se limita al deterioro que haya (796);
--   · venta: precio − costes − valor en libros, a la 766 (beneficio) o a la 666 (pérdida). La baja exige transferir los
--     riesgos (apartado 4), como el descuento y el factoring del ADR 0074: aquí la venta en firme los transfiere.
-- Cuentas (250, 251, 540, 541, 546, 473, 760, 761, 763, 663, 666, 766, 669, 696, 796, 296, 297) PENDIENTES DE
-- VALIDAR con el cuadro de cuentas del PGC PYMES (AF-124: Control las citó de memoria). La 296 / 696 no están en el
-- cuadro que carga el ERP; el Balance y la PyG ya las colocan (0016, 0089).
-- El caso «Salsas Laurisilva»: de junio a octubre de 2026, la participación (coste), el dividendo de antes de la compra,
-- el bono (coste amortizado) y las acciones (negociar). El 31-12 lo hace quien estudia desde el cierre.
-- Correcciones de Control (AF-122, AF-123): solo textos (ADR 0073, 0074, 0099, README, i18n).
-- Pruebas: fase 112 (nueva); fases 54 y 58 (el paso «activos financieros» es el 11 del asistente de cierre).
-- Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Tablas
-- ---------------------------------------------------------------------
create table if not exists erp.financial_assets (
  id                uuid primary key default gen_random_uuid(),
  company_id        uuid not null references erp.companies (id) on delete cascade,
  code              text not null,
  name              text not null,
  instrument        text not null check (instrument in ('equity', 'debt')),               -- patrimonio o deuda
  category          text not null check (category in ('trading', 'amortized_cost', 'cost')),
  purchase_date     date not null,
  quantity          numeric(14, 4),                                                       -- títulos (si los hay)
  price             numeric(14, 2) not null check (price > 0),                            -- precio total pagado
  costs             numeric(14, 2) not null default 0 check (costs >= 0),                 -- costes de transacción
  nominal           numeric(14, 2),                                                       -- deuda: nominal
  coupon_rate       numeric(9, 4),                                                        -- deuda: cupón anual en %
  maturity_date     date,                                                                 -- deuda: vencimiento
  initial_value     numeric(14, 2) not null,                                              -- valor inicial en libros
  effective_rate    numeric(16, 12),                                                      -- TIE (coste amortizado)
  account_id        uuid not null references erp.gl_accounts (id),                        -- 250 / 251 / 540 / 541
  status            text not null default 'active' check (status in ('active', 'sold')),
  sold_date         date,
  purchase_entry_id uuid references erp.journal_entries (id) on delete set null,
  created_by        uuid default auth.uid(),
  created_at        timestamptz not null default now(),
  unique (company_id, code),
  check (instrument = 'debt' or (nominal is null and coupon_rate is null and maturity_date is null)),
  check (category <> 'amortized_cost' or (instrument = 'debt' and nominal > 0 and coupon_rate >= 0 and maturity_date > purchase_date)),
  check (category <> 'cost' or instrument = 'equity')
);
comment on table erp.financial_assets is 'Financial assets of the SME chart (NRV 8): trading, amortized cost and cost. The category is chosen at purchase and never changes.';

create table if not exists erp.financial_asset_events (
  id                uuid primary key default gen_random_uuid(),
  asset_id          uuid not null references erp.financial_assets (id) on delete cascade,
  company_id        uuid not null references erp.companies (id) on delete cascade,
  kind              text not null check (kind in ('purchase', 'dividend', 'interest', 'fair_value', 'impairment', 'sale')),
  event_date        date not null,
  amount            numeric(14, 2) not null default 0,        -- el importe principal del paso (interés, dividendo bruto, precio…)
  gross_change      numeric(14, 2) not null default 0,        -- cambio en la cuenta de la inversión (250 / 251 / 540 / 541)
  accrued_change    numeric(14, 2) not null default 0,        -- cambio en el cupón devengado (546)
  impairment_change numeric(14, 2) not null default 0,        -- cambio en el deterioro acumulado (2960 / 2970); + = más deterioro
  cash              numeric(14, 2) not null default 0,        -- entrada (+) o salida (−) de dinero
  withholding       numeric(14, 2) not null default 0,        -- retención (473)
  pnl               numeric(14, 2) not null default 0,        -- efecto en la PyG (+ ingreso, − gasto)
  detail            jsonb not null default '{}',
  entry_id          uuid references erp.journal_entries (id) on delete set null,
  created_by        uuid default auth.uid(),
  created_at        timestamptz not null default now()
);
comment on table erp.financial_asset_events is 'Steps of a financial asset (purchase, dividend, interest, fair value, impairment, sale) with their effect on each account';
create index if not exists financial_asset_events_asset on erp.financial_asset_events (asset_id, event_date);
create index if not exists financial_asset_events_company on erp.financial_asset_events (company_id);
create index if not exists financial_asset_events_entry on erp.financial_asset_events (entry_id);
create index if not exists financial_assets_account on erp.financial_assets (account_id);
create index if not exists financial_assets_entry on erp.financial_assets (purchase_entry_id);
-- Un paso de cierre por activo y fecha (cargar dos veces no duplica)
create unique index if not exists financial_asset_events_year_end on erp.financial_asset_events (asset_id, kind, event_date)
  where kind in ('interest', 'fair_value', 'impairment');

alter table erp.financial_assets enable row level security;
alter table erp.financial_asset_events enable row level security;
drop policy if exists read on erp.financial_assets;
drop policy if exists read on erp.financial_asset_events;
create policy read on erp.financial_assets for select to authenticated using (erp.can_read(company_id));
create policy read on erp.financial_asset_events for select to authenticated using (erp.can_read(company_id));
revoke all on erp.financial_assets, erp.financial_asset_events from anon, public;
revoke insert, update, delete, truncate on erp.financial_assets, erp.financial_asset_events from authenticated;
grant select on erp.financial_assets, erp.financial_asset_events to authenticated;

-- La categoría (y la clase de instrumento) no se cambian después de la compra (criterio 1 de AF-124)
create or replace function erp.tg_financial_asset_category()
returns trigger language plpgsql set search_path = erp, public as $$
begin
  if new.category is distinct from old.category or new.instrument is distinct from old.instrument then
    raise exception 'The category of a financial asset cannot be changed after the purchase';
  end if;
  return new;
end $$;
drop trigger if exists financial_asset_category on erp.financial_assets;
create trigger financial_asset_category before update on erp.financial_assets
  for each row execute function erp.tg_financial_asset_category();

-- La 296 y la 696 no estaban en el cuadro que carga el ERP (pendientes de validar con el PGC PYMES, AF-124). El Balance y
-- la PyG ya las colocan (0016 y 0089). Se añaden a la plantilla y a las empresas que existen, como en la 0064
insert into erp.coa_template (account_no, name, name_en, account_category) values
('296', 'Deterioro de valor de participaciones en el patrimonio neto a largo plazo', 'Impairment of long-term equity investments', 'asset'),
('696', 'Pérdidas por deterioro de participaciones y valores representativos de deuda a largo plazo', 'Impairment losses on long-term equity investments and debt securities', 'expense')
on conflict (account_no) do nothing;
insert into erp.gl_accounts (company_id, account_no, name, name_en, account_type, template_account, account_category)
select c.id, t.account_no, t.name, t.name_en, 'heading', t.account_no, t.account_category
from erp.companies c cross join erp.coa_template t
where t.account_no in ('296', '696')
  and exists (select 1 from erp.gl_accounts g where g.company_id = c.id and g.account_no = '29')
  and not exists (select 1 from erp.gl_accounts g where g.company_id = c.id and g.account_no = t.account_no);

-- ---------------------------------------------------------------------
-- 2) Cálculos puros: meses enteros, TIE y tabla
-- ---------------------------------------------------------------------
-- Meses enteros entre el inicio de un periodo y el día en que termina (del 01-07 al 31-12: 6; del 31-12 al 30-06: 6)
create or replace function erp.fa_months(p_from date, p_to date) returns int
language sql immutable as $$
  select (extract(year from age(p_to + 1, p_from)) * 12 + extract(month from age(p_to + 1, p_from)))::int;
$$;

-- El TIE de un bono con cupón anual: el tipo que iguala el valor inicial con los cobros (cupones y nominal al final).
-- Bisección hasta 1e-12 (el valor actual baja al subir el tipo)
create or replace function erp.fa_effective_rate(p_initial numeric, p_nominal numeric, p_coupon_rate numeric, p_years int)
returns numeric language plpgsql immutable set jit = off as $$
declare lo numeric := -0.99; hi numeric := 10; m numeric; pv numeric; c numeric := p_nominal * p_coupon_rate / 100; i int;
begin
  if p_initial is null or p_initial <= 0 or p_nominal is null or p_nominal <= 0 or p_years is null or p_years < 1 then
    raise exception 'The effective rate needs an initial value, a nominal and at least one year';
  end if;
  for i in 1 .. 200 loop
    m := (lo + hi) / 2;
    pv := 0;
    for t in 1 .. p_years loop
      pv := pv + (c + case when t = p_years then p_nominal else 0 end) / power(1 + m, t);
    end loop;
    if pv > p_initial then lo := m; else hi := m; end if;
    exit when hi - lo < 1e-14;
  end loop;
  return round((lo + hi) / 2, 12);
end $$;

-- La tabla del coste amortizado: valor al inicio, interés (TIE), cobro y valor al final, año a año.
-- El valor de cada año se redondea a céntimos y el interés es la diferencia: la tabla cierra en 0,00
create or replace function erp.fa_schedule_calc(p_initial numeric, p_nominal numeric, p_coupon_rate numeric, p_years int, p_rate numeric)
returns table (year int, opening numeric, interest numeric, cash numeric, closing numeric)
language plpgsql immutable set jit = off as $$
declare b numeric := p_initial; prev numeric := round(p_initial, 2); c numeric := round(p_nominal * p_coupon_rate / 100, 2);
begin
  for t in 1 .. p_years loop
    year := t;
    opening := prev;
    cash := c + case when t = p_years then p_nominal else 0 end;
    b := b * (1 + p_rate) - cash;
    closing := round(b, 2);
    if t = p_years and abs(closing) < 0.01 then closing := 0; end if;   -- el último año cierra en 0
    interest := closing - opening + cash;
    prev := closing;
    return next;
  end loop;
end $$;

-- Años enteros de un bono (de la compra al vencimiento); los cupones van en cada aniversario
create or replace function erp.fa_years(p_purchase date, p_maturity date) returns int
language plpgsql immutable as $$
declare m int := erp.fa_months(p_purchase, p_maturity);
begin
  if m < 12 or m % 12 <> 0 then
    raise exception 'The bond must mature a whole number of years after the purchase (annual coupons)';
  end if;
  return m / 12;
end $$;

-- ---------------------------------------------------------------------
-- 3) Estado de un activo y cuentas
-- ---------------------------------------------------------------------
-- Lo que hay en cada cuenta: la inversión (bruto), el cupón devengado, el deterioro y el valor en libros
create or replace function erp.fa_state(p_asset uuid, p_date date default null)
returns jsonb language sql stable security definer set search_path = erp, public as $$
  select jsonb_build_object(
    'gross', coalesce(sum(e.gross_change), 0),
    'accrued', coalesce(sum(e.accrued_change), 0),
    'impairment', coalesce(sum(e.impairment_change), 0),
    'carrying', coalesce(sum(e.gross_change + e.accrued_change - e.impairment_change), 0),
    'last_date', max(e.event_date),
    'last_interest', max(e.event_date) filter (where e.kind = 'interest'))
  from erp.financial_asset_events e
  where e.asset_id = p_asset and (p_date is null or e.event_date <= p_date);
$$;
revoke all on function erp.fa_state(uuid, date) from public, anon, authenticated;

-- La cuenta de la inversión según su clase y su categoría (pendientes de validar con el cuadro del PGC PYMES)
create or replace function erp.fa_account(p_company uuid, p_instrument text, p_category text, p_purchase date, p_maturity date)
returns uuid language plpgsql security definer set search_path = erp, public as $$
begin
  if p_category = 'cost' and p_instrument = 'equity' then
    return erp.adjust_account(p_company, '250', 'Inversiones financieras a largo plazo en instrumentos de patrimonio');
  elsif p_category = 'trading' and p_instrument = 'equity' then
    return erp.adjust_account(p_company, '540', 'Inversiones financieras a corto plazo en instrumentos de patrimonio');
  elsif p_instrument = 'debt' and (p_category = 'trading' or p_maturity <= p_purchase + interval '1 year') then
    return erp.adjust_account(p_company, '541', 'Valores representativos de deuda a corto plazo');
  elsif p_category = 'amortized_cost' and p_instrument = 'debt' then
    return erp.adjust_account(p_company, '251', 'Valores representativos de deuda a largo plazo');
  end if;
  raise exception 'Category % does not fit instrument %: amortized cost is for debt, cost is for equity', p_category, p_instrument;
end $$;
revoke all on function erp.fa_account(uuid, text, text, date, date) from public, anon, authenticated;

-- El deterioro acumulado de una inversión: 2960 (patrimonio a coste) o 2970 (deuda)
create or replace function erp.fa_impairment_accounts(p erp.financial_assets, out allowance uuid, out loss uuid, out reversal uuid)
language plpgsql security definer set search_path = erp, public as $$
begin
  allowance := case when p.instrument = 'equity'
    then erp.adjust_account(p.company_id, '296', 'Deterioro de valor de participaciones en el patrimonio neto a largo plazo')
    else erp.adjust_account(p.company_id, '297', 'Deterioro de valor de valores representativos de deuda a largo plazo') end;
  loss := erp.adjust_account(p.company_id, '696', 'Pérdidas por deterioro de participaciones y valores representativos de deuda a largo plazo');
  reversal := erp.adjust_account(p.company_id, '796', 'Reversión del deterioro de participaciones y valores representativos de deuda a largo plazo');
end $$;
revoke all on function erp.fa_impairment_accounts(erp.financial_assets) from public, anon, authenticated;

-- Lee un activo para cambiarlo: existe, se puede escribir, está vivo y la fecha no va hacia atrás
create or replace function erp.fa_open(p_asset uuid, p_date date) returns erp.financial_assets
language plpgsql security definer set search_path = erp, public as $$
declare v erp.financial_assets; v_last date;
begin
  select * into v from erp.financial_assets where id = p_asset for update;
  if not found or not erp.can_write(v.company_id) then raise exception 'Financial asset not found (or no permission)'; end if;
  if p_date is null then raise exception 'The date is required'; end if;
  if v.status <> 'active' then raise exception 'The financial asset % has already been sold', v.code; end if;
  select max(event_date) into v_last from erp.financial_asset_events where asset_id = v.id;
  if p_date < coalesce(v_last, v.purchase_date) then
    raise exception 'The date cannot be earlier than the last step of the asset (%)', coalesce(v_last, v.purchase_date);
  end if;
  return v;
end $$;
revoke all on function erp.fa_open(uuid, date) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 4) Comprar
-- ---------------------------------------------------------------------
--   p: {company_id, code, name, instrument, category, purchase_date, quantity?, price | unit_price, costs?,
--       nominal?, coupon_rate?, maturity_date?, cash_account_no}
--   Coste amortizado y coste: inversión D (precio + costes) / 57 H.
--   Negociar: inversión D (precio) + 669 D (costes) / 57 H.
create or replace function erp.fa_post_purchase(p jsonb)
returns uuid
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_code    text := btrim(coalesce(p->>'code', ''));
  v_name    text := btrim(coalesce(p->>'name', ''));
  v_ins     text := p->>'instrument';
  v_cat     text := p->>'category';
  v_date    date := (p->>'purchase_date')::date;
  v_qty     numeric := nullif(p->>'quantity', '')::numeric;
  v_price   numeric := round(coalesce(nullif(p->>'price', '')::numeric, nullif(p->>'unit_price', '')::numeric * nullif(p->>'quantity', '')::numeric), 2);
  v_costs   numeric := round(coalesce(nullif(p->>'costs', '')::numeric, 0), 2);
  v_nom     numeric := nullif(p->>'nominal', '')::numeric;
  v_cpn     numeric := nullif(p->>'coupon_rate', '')::numeric;
  v_mat     date := nullif(p->>'maturity_date', '')::date;
  v_cash    erp.gl_accounts;
  v_acc     uuid;
  v_init    numeric;
  v_rate    numeric;
  v_id      uuid;
  v_e       record;
  v_lines   jsonb;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_code = '' or v_name = '' then raise exception 'The financial asset needs a code and a name'; end if;
  if v_ins not in ('equity', 'debt') then raise exception 'Unknown instrument: %', coalesce(v_ins, '—'); end if;
  if v_cat not in ('trading', 'amortized_cost', 'cost') then raise exception 'Unknown category: %', coalesce(v_cat, '—'); end if;
  if v_date is null then raise exception 'The date is required'; end if;
  if v_price is null or v_price <= 0 then raise exception 'The purchase price must be greater than zero'; end if;
  if v_costs < 0 then raise exception 'Transaction costs cannot be negative'; end if;
  if exists (select 1 from erp.financial_assets where company_id = v_company and code = v_code) then
    raise exception 'There is already a financial asset with code %', v_code;
  end if;
  if v_ins = 'equity' then v_nom := null; v_cpn := null; v_mat := null; end if;
  if v_cat = 'amortized_cost' then
    if v_nom is null or v_nom <= 0 or v_cpn is null or v_cpn < 0 or v_mat is null then
      raise exception 'A bond at amortized cost needs its nominal, coupon and maturity';
    end if;
  end if;
  v_cash := erp.bill_cash(v_company, coalesce(p->>'cash_account_no', ''));
  v_acc := erp.fa_account(v_company, v_ins, v_cat, v_date, v_mat);
  -- 2.1.1 y 2.3.1: precio + costes (criterio del ERP) · 2.2.1: en los de negociar, los costes a la PyG
  v_init := case when v_cat = 'trading' then v_price else v_price + v_costs end;
  if v_cat = 'amortized_cost' then
    v_rate := erp.fa_effective_rate(v_init, v_nom, v_cpn, erp.fa_years(v_date, v_mat));
  end if;
  v_lines := jsonb_build_array(jsonb_build_object('a', v_acc, 'd', v_init));
  if v_cat = 'trading' and v_costs > 0 then
    v_lines := v_lines || jsonb_build_object('a', erp.adjust_account(v_company, '669', 'Otros gastos financieros'), 'd', v_costs);
  end if;
  v_lines := v_lines || jsonb_build_object('a', v_cash.id, 'c', v_price + v_costs);
  select * into v_e from erp.bill_post(v_company, v_date, 'Compra de ' || v_name, v_code, v_lines);
  insert into erp.financial_assets (company_id, code, name, instrument, category, purchase_date, quantity, price, costs, nominal,
                                    coupon_rate, maturity_date, initial_value, effective_rate, account_id, purchase_entry_id)
  values (v_company, v_code, v_name, v_ins, v_cat, v_date, v_qty, v_price, v_costs, v_nom, v_cpn, v_mat, v_init, v_rate, v_acc, v_e.entry_id)
  returning id into v_id;
  insert into erp.financial_asset_events (asset_id, company_id, kind, event_date, amount, gross_change, cash, pnl, entry_id, detail)
  values (v_id, v_company, 'purchase', v_date, v_price, v_init, -(v_price + v_costs),
          case when v_cat = 'trading' then -v_costs else 0 end, v_e.entry_id,
          jsonb_build_object('costs', v_costs, 'costs_to_pl', v_cat = 'trading', 'cash_account_id', v_cash.id));
  return v_id;
end $$;

-- ---------------------------------------------------------------------
-- 5) Dividendo
-- ---------------------------------------------------------------------
--   p: {asset_id, date, amount (bruto), withholding_pct? (19), pre_acquisition (bool), cash_account_no}
--   Normal: 57 D (líquido) + 473 D (retención) / 760 H (bruto).
--   De beneficios anteriores a la compra (apartado 3): 57 D + 473 D / inversión H (no es ingreso).
create or replace function erp.fa_post_dividend(p jsonb)
returns integer
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v       erp.financial_assets;
  v_date  date := (p->>'date')::date;
  v_gross numeric := round(nullif(p->>'amount', '')::numeric, 2);
  v_pct   numeric := coalesce(nullif(p->>'withholding_pct', '')::numeric, 19);
  v_pre   boolean := coalesce((p->>'pre_acquisition')::boolean, false);
  v_wh    numeric;
  v_cash  erp.gl_accounts;
  v_cr    uuid;
  v_e     record;
  st      jsonb;
begin
  v := erp.fa_open((p->>'asset_id')::uuid, v_date);
  if v.instrument <> 'equity' then raise exception 'Only equity instruments pay dividends'; end if;
  if v_gross is null or v_gross <= 0 then raise exception 'The dividend must be greater than zero'; end if;
  if v_pct < 0 or v_pct > 100 then raise exception 'The withholding must be between 0 %% and 100 %%'; end if;
  st := erp.fa_state(v.id);
  if v_pre and v_gross > (st->>'gross')::numeric then
    raise exception 'A dividend from profits before the purchase cannot exceed the investment (%)', st->>'gross';
  end if;
  v_cash := erp.bill_cash(v.company_id, coalesce(p->>'cash_account_no', ''));
  v_wh := round(v_gross * v_pct / 100, 2);
  v_cr := case when v_pre then v.account_id
               else erp.adjust_account(v.company_id, '760', 'Ingresos de participaciones en instrumentos de patrimonio') end;
  select * into v_e from erp.bill_post(v.company_id, v_date,
    'Dividendo de ' || v.name || case when v_pre then ' (beneficios anteriores a la compra: reduce la inversión)' else '' end,
    v.code, jsonb_build_array(
      jsonb_build_object('a', v_cash.id, 'd', v_gross - v_wh),
      jsonb_build_object('a', erp.adjust_account(v.company_id, '473', 'Hacienda Pública, retenciones y pagos a cuenta'), 'd', v_wh),
      jsonb_build_object('a', v_cr, 'c', v_gross)));
  insert into erp.financial_asset_events (asset_id, company_id, kind, event_date, amount, gross_change, cash, withholding, pnl, entry_id, detail)
  values (v.id, v.company_id, 'dividend', v_date, v_gross, case when v_pre then -v_gross else 0 end, v_gross - v_wh, v_wh,
          case when v_pre then 0 else v_gross end, v_e.entry_id,
          jsonb_build_object('pre_acquisition', v_pre, 'withholding_pct', v_pct, 'profits_year', p->'profits_year', 'cash_account_id', v_cash.id));
  return v_e.entry_no;
end $$;

-- ---------------------------------------------------------------------
-- 6) Cierre: intereses (TIE), valor razonable y deterioro
-- ---------------------------------------------------------------------
-- El interés de un bono hasta una fecha: desde la compra o desde el último devengo, en meses enteros
create or replace function erp.fa_interest_calc(p_asset uuid, p_date date)
returns jsonb language plpgsql stable security definer set search_path = erp, public as $$
declare v erp.financial_assets; st jsonb; v_from date; m int; v_int numeric; v_cpn numeric; v_next date; k int := 1;
begin
  select * into v from erp.financial_assets where id = p_asset;
  st := erp.fa_state(p_asset, p_date);
  v_from := coalesce((st->>'last_interest')::date, v.purchase_date);
  m := greatest(erp.fa_months(v_from, p_date), 0);
  -- Sin cobro de cupones todavía: el devengo no puede pasar por encima de un vencimiento de cupón
  loop
    v_next := (v.purchase_date + make_interval(years => k))::date - 1;
    exit when v_next >= v_from;
    k := k + 1;
  end loop;
  if v_next < p_date then
    raise exception 'The coupon of % has not been collected: the accrual stops at that date', v_next;
  end if;
  v_int := round((st->>'carrying')::numeric * (power(1 + v.effective_rate, m / 12.0) - 1), 2);
  v_cpn := round(v.nominal * v.coupon_rate / 100 * m / 12, 2);
  return jsonb_build_object('from', v_from, 'months', m, 'carrying', (st->>'carrying')::numeric, 'rate', v.effective_rate,
    'interest', v_int, 'coupon', v_cpn, 'to_investment', v_int - v_cpn);
end $$;
revoke all on function erp.fa_interest_calc(uuid, date) from public, anon, authenticated;

-- Lo que propone el cierre para cada activo vivo; dice qué datos faltan (valor razonable, importe recuperable)
create or replace function erp.fa_year_end_preview(p_company uuid, p_date date)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare r jsonb := '[]'; a erp.financial_assets; st jsonb; ic jsonb; v_kind text; v_done boolean;
begin
  if not erp.can_read(p_company) then raise exception 'Financial assets not found (or no permission)'; end if;
  for a in select * from erp.financial_assets where company_id = p_company and status = 'active' and purchase_date <= p_date order by purchase_date, code loop
    st := erp.fa_state(a.id, p_date);
    v_kind := case a.category when 'amortized_cost' then 'interest' when 'trading' then 'fair_value' else 'impairment' end;
    v_done := exists (select 1 from erp.financial_asset_events e where e.asset_id = a.id and e.kind = v_kind and e.event_date = p_date);
    ic := null;
    if a.category = 'amortized_cost' and not v_done then
      begin ic := erp.fa_interest_calc(a.id, p_date); exception when others then ic := jsonb_build_object('error', sqlerrm); end;
    end if;
    r := r || jsonb_build_object('asset_id', a.id, 'code', a.code, 'name', a.name, 'category', a.category, 'instrument', a.instrument,
      'quantity', a.quantity, 'step', v_kind, 'done', v_done, 'state', st, 'interest', ic,
      'needs', case a.category when 'trading' then 'fair_value' when 'cost' then 'recoverable' else null end);
  end loop;
  return jsonb_build_object('date', p_date, 'assets', r,
    'pending', (select count(*) from jsonb_array_elements(r) x where not (x->>'done')::boolean));
end $$;

--   p: {company_id, date, values: [{asset_id, fair_value | unit_price, recoverable}]}
--   · coste amortizado: 546 D (cupón) + inversión D (resto) / 761 H (interés); con «recoverable», deterioro 696 / 2970;
--   · negociar: valor razonable (fair_value, o unit_price × títulos) − valor en libros → 763 o 663;
--   · coste: valor en libros − importe recuperable → 696 D / 2960 H (o reversión 2960 D / 796 H, como mucho lo deteriorado).
--   Hace los activos que aún no tienen su paso en esa fecha; los de negociar necesitan su valor razonable.
create or replace function erp.fa_year_end(p jsonb)
returns jsonb
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date    date := (p->>'date')::date;
  a         erp.financial_assets;
  st        jsonb;
  val       jsonb;
  ic        jsonb;
  v_fv      numeric;
  v_rec     numeric;
  v_diff    numeric;
  v_entry   uuid;
  v_imp     record;
  v_out     jsonb := '[]';
  v_name    text;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_date is null then raise exception 'The date is required'; end if;
  for a in select * from erp.financial_assets where company_id = v_company and status = 'active' and purchase_date <= v_date
           order by purchase_date, code for update loop
    select x into val from jsonb_array_elements(coalesce(p->'values', '[]')) x where x->>'asset_id' = a.id::text;
    if exists (select 1 from erp.financial_asset_events e where e.asset_id = a.id and e.event_date > v_date) then
      raise exception 'The date cannot be earlier than the last step of the asset (%)', a.code;
    end if;
    st := erp.fa_state(a.id, v_date);

    if a.category = 'amortized_cost' then
      if not exists (select 1 from erp.financial_asset_events e where e.asset_id = a.id and e.kind = 'interest' and e.event_date = v_date) then
        ic := erp.fa_interest_calc(a.id, v_date);
        if (ic->>'interest')::numeric <> 0 then
          select entry_id into v_entry from erp.bill_post(a.company_id, v_date, 'Intereses por el tipo efectivo de ' || a.name, a.code, jsonb_build_array(
            jsonb_build_object('a', erp.adjust_account(a.company_id, '546', 'Intereses a corto plazo de valores representativos de deudas'), 'd', (ic->>'coupon')::numeric),
            jsonb_build_object('a', a.account_id, 'd', (ic->>'to_investment')::numeric),
            jsonb_build_object('a', erp.adjust_account(a.company_id, '761', 'Ingresos de valores representativos de deuda'), 'c', (ic->>'interest')::numeric)));
        else
          v_entry := null;
        end if;
        insert into erp.financial_asset_events (asset_id, company_id, kind, event_date, amount, gross_change, accrued_change, pnl, entry_id, detail)
        values (a.id, a.company_id, 'interest', v_date, (ic->>'interest')::numeric, (ic->>'to_investment')::numeric, (ic->>'coupon')::numeric,
                (ic->>'interest')::numeric, v_entry, ic);
        v_out := v_out || jsonb_build_object('code', a.code, 'step', 'interest', 'amount', (ic->>'interest')::numeric,
                                             'coupon', (ic->>'coupon')::numeric, 'to_investment', (ic->>'to_investment')::numeric);
        st := erp.fa_state(a.id, v_date);
      end if;
      v_rec := nullif(val->>'recoverable', '')::numeric;
    elsif a.category = 'trading' then
      if exists (select 1 from erp.financial_asset_events e where e.asset_id = a.id and e.kind = 'fair_value' and e.event_date = v_date) then continue; end if;
      v_fv := round(coalesce(nullif(val->>'fair_value', '')::numeric, nullif(val->>'unit_price', '')::numeric * a.quantity), 2);
      if v_fv is null or v_fv < 0 then raise exception 'Give the fair value of % at %', a.code, v_date; end if;
      v_diff := v_fv - (st->>'gross')::numeric;
      v_entry := null;
      if v_diff > 0 then
        select entry_id into v_entry from erp.bill_post(a.company_id, v_date, 'Valor razonable de ' || a.name || ' (beneficio)', a.code, jsonb_build_array(
          jsonb_build_object('a', a.account_id, 'd', v_diff),
          jsonb_build_object('a', erp.adjust_account(a.company_id, '763', 'Beneficios por valoración de instrumentos financieros por su valor razonable'), 'c', v_diff)));
      elsif v_diff < 0 then
        select entry_id into v_entry from erp.bill_post(a.company_id, v_date, 'Valor razonable de ' || a.name || ' (pérdida)', a.code, jsonb_build_array(
          jsonb_build_object('a', erp.adjust_account(a.company_id, '663', 'Pérdidas por valoración de instrumentos financieros por su valor razonable'), 'd', -v_diff),
          jsonb_build_object('a', a.account_id, 'c', -v_diff)));
      end if;
      insert into erp.financial_asset_events (asset_id, company_id, kind, event_date, amount, gross_change, pnl, entry_id, detail)
      values (a.id, a.company_id, 'fair_value', v_date, v_fv, v_diff, v_diff, v_entry,
              jsonb_build_object('fair_value', v_fv, 'previous', (st->>'gross')::numeric, 'unit_price', val->'unit_price'));
      v_out := v_out || jsonb_build_object('code', a.code, 'step', 'fair_value', 'amount', v_diff, 'fair_value', v_fv);
      continue;
    else
      v_rec := nullif(val->>'recoverable', '')::numeric;
    end if;

    -- Deterioro (coste, y coste amortizado si se da el valor actual de los flujos esperados)
    if exists (select 1 from erp.financial_asset_events e where e.asset_id = a.id and e.kind = 'impairment' and e.event_date = v_date) then continue; end if;
    if a.category = 'amortized_cost' and v_rec is null then continue; end if;
    v_rec := round(coalesce(v_rec, (st->>'carrying')::numeric), 2);
    if v_rec < 0 then raise exception 'The recoverable amount cannot be negative'; end if;
    v_diff := (st->>'carrying')::numeric - v_rec;                                   -- + deterioro · − reversión
    if v_diff < 0 then v_diff := -least(-v_diff, (st->>'impairment')::numeric); end if;  -- la reversión, como mucho lo deteriorado
    v_entry := null;
    if v_diff <> 0 then
      select * into v_imp from erp.fa_impairment_accounts(a);
      v_name := case when v_diff > 0 then 'Deterioro de ' else 'Reversión del deterioro de ' end || a.name;
      select entry_id into v_entry from erp.bill_post(a.company_id, v_date, v_name, a.code, case when v_diff > 0 then
        jsonb_build_array(jsonb_build_object('a', v_imp.loss, 'd', v_diff), jsonb_build_object('a', v_imp.allowance, 'c', v_diff))
      else
        jsonb_build_array(jsonb_build_object('a', v_imp.allowance, 'd', -v_diff), jsonb_build_object('a', v_imp.reversal, 'c', -v_diff))
      end);
    end if;
    insert into erp.financial_asset_events (asset_id, company_id, kind, event_date, amount, impairment_change, pnl, entry_id, detail)
    values (a.id, a.company_id, 'impairment', v_date, v_rec, v_diff, -v_diff, v_entry,
            jsonb_build_object('recoverable', v_rec, 'carrying', (st->>'carrying')::numeric));
    v_out := v_out || jsonb_build_object('code', a.code, 'step', 'impairment', 'amount', v_diff, 'recoverable', v_rec);
  end loop;
  return jsonb_build_object('date', v_date, 'steps', v_out);
end $$;

-- ---------------------------------------------------------------------
-- 7) Venta
-- ---------------------------------------------------------------------
--   p: {asset_id, date, price | unit_price, costs?, cash_account_no}
--   57 D (precio − costes) + deterioro D / inversión H + 546 H ± 766 H / 666 D. Se vende entero.
create or replace function erp.fa_post_sale(p jsonb)
returns integer
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v       erp.financial_assets;
  v_date  date := (p->>'date')::date;
  v_price numeric;
  v_costs numeric := round(coalesce(nullif(p->>'costs', '')::numeric, 0), 2);
  v_cash  erp.gl_accounts;
  st      jsonb;
  v_res   numeric;
  v_lines jsonb;
  v_imp   record;
  v_e     record;
begin
  v := erp.fa_open((p->>'asset_id')::uuid, v_date);
  v_price := round(coalesce(nullif(p->>'price', '')::numeric, nullif(p->>'unit_price', '')::numeric * v.quantity), 2);
  if v_price is null or v_price <= 0 then raise exception 'The sale price must be greater than zero'; end if;
  if v_costs < 0 then raise exception 'Transaction costs cannot be negative'; end if;
  v_cash := erp.bill_cash(v.company_id, coalesce(p->>'cash_account_no', ''));
  st := erp.fa_state(v.id);
  v_res := v_price - v_costs - (st->>'carrying')::numeric;                -- + beneficio · − pérdida
  v_lines := jsonb_build_array(jsonb_build_object('a', v_cash.id, 'd', v_price - v_costs));
  if (st->>'impairment')::numeric <> 0 then
    select * into v_imp from erp.fa_impairment_accounts(v);
    v_lines := v_lines || jsonb_build_object('a', v_imp.allowance, 'd', (st->>'impairment')::numeric);
  end if;
  v_lines := v_lines || jsonb_build_object('a', v.account_id, 'c', (st->>'gross')::numeric);
  if (st->>'accrued')::numeric <> 0 then
    v_lines := v_lines || jsonb_build_object('a', erp.adjust_account(v.company_id, '546', 'Intereses a corto plazo de valores representativos de deudas'),
                                             'c', (st->>'accrued')::numeric);
  end if;
  if v_res > 0 then
    v_lines := v_lines || jsonb_build_object('a', erp.adjust_account(v.company_id, '766', 'Beneficios en participaciones y valores representativos de deuda'), 'c', v_res);
  elsif v_res < 0 then
    v_lines := v_lines || jsonb_build_object('a', erp.adjust_account(v.company_id, '666', 'Pérdidas en participaciones y valores representativos de deuda'), 'd', -v_res);
  end if;
  select * into v_e from erp.bill_post(v.company_id, v_date, 'Venta de ' || v.name, v.code, v_lines);
  insert into erp.financial_asset_events (asset_id, company_id, kind, event_date, amount, gross_change, accrued_change, impairment_change,
                                          cash, pnl, entry_id, detail)
  values (v.id, v.company_id, 'sale', v_date, v_price, -(st->>'gross')::numeric, -(st->>'accrued')::numeric, -(st->>'impairment')::numeric,
          v_price - v_costs, v_res, v_e.entry_id,
          jsonb_build_object('costs', v_costs, 'carrying', (st->>'carrying')::numeric, 'result', v_res, 'cash_account_id', v_cash.id));
  update erp.financial_assets set status = 'sold', sold_date = v_date where id = v.id;
  return v_e.entry_no;
end $$;

-- ---------------------------------------------------------------------
-- 8) Lectura para la pantalla: activos, estado, pasos y tabla del TIE
-- ---------------------------------------------------------------------
create or replace function erp.fa_schedule(p_asset uuid)
returns table (year int, start_date date, end_date date, opening numeric, interest numeric, cash numeric, closing numeric)
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v erp.financial_assets;
begin
  select * into v from erp.financial_assets where id = p_asset;
  if not found or not erp.can_read(v.company_id) then raise exception 'Financial asset not found (or no permission)'; end if;
  if v.category <> 'amortized_cost' then return; end if;
  return query
  select s.year, (v.purchase_date + make_interval(years => s.year - 1))::date, (v.purchase_date + make_interval(years => s.year))::date - 1,
         s.opening, s.interest, s.cash, s.closing
  from erp.fa_schedule_calc(v.initial_value, v.nominal, v.coupon_rate, erp.fa_years(v.purchase_date, v.maturity_date), v.effective_rate) s;
end $$;

create or replace function erp.fa_overview(p_company uuid)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
begin
  if not erp.can_read(p_company) then raise exception 'Financial assets not found (or no permission)'; end if;
  return jsonb_build_object('assets', coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', a.id, 'code', a.code, 'name', a.name, 'instrument', a.instrument, 'category', a.category, 'purchase_date', a.purchase_date,
      'quantity', a.quantity, 'price', a.price, 'costs', a.costs, 'nominal', a.nominal, 'coupon_rate', a.coupon_rate,
      'maturity_date', a.maturity_date, 'initial_value', a.initial_value, 'effective_rate', a.effective_rate, 'status', a.status,
      'sold_date', a.sold_date, 'account_no', g.account_no, 'state', erp.fa_state(a.id),
      'events', coalesce((select jsonb_agg(jsonb_build_object('kind', e.kind, 'date', e.event_date, 'amount', e.amount,
                            'gross_change', e.gross_change, 'accrued_change', e.accrued_change, 'impairment_change', e.impairment_change,
                            'cash', e.cash, 'withholding', e.withholding, 'pnl', e.pnl, 'detail', e.detail,
                            'entry_no', j.entry_no, 'year', fy.year) order by e.event_date, e.created_at)
                          from erp.financial_asset_events e left join erp.journal_entries j on j.id = e.entry_id
                          left join erp.fiscal_years fy on fy.id = j.fiscal_year_id where e.asset_id = a.id), '[]'),
      'schedule', case when a.category = 'amortized_cost' then (select jsonb_agg(to_jsonb(s) order by s.year) from erp.fa_schedule(a.id) s) end)
      order by a.purchase_date, a.code)
    from erp.financial_assets a join erp.gl_accounts g on g.id = a.account_id where a.company_id = p_company), '[]'));
end $$;

revoke all on function erp.fa_months(date, date), erp.fa_effective_rate(numeric, numeric, numeric, int),
  erp.fa_schedule_calc(numeric, numeric, numeric, int, numeric), erp.fa_years(date, date), erp.fa_post_purchase(jsonb),
  erp.fa_post_dividend(jsonb), erp.fa_year_end_preview(uuid, date), erp.fa_year_end(jsonb), erp.fa_post_sale(jsonb),
  erp.fa_schedule(uuid), erp.fa_overview(uuid) from public, anon;
grant execute on function erp.fa_months(date, date), erp.fa_effective_rate(numeric, numeric, numeric, int),
  erp.fa_schedule_calc(numeric, numeric, numeric, int, numeric), erp.fa_years(date, date), erp.fa_post_purchase(jsonb),
  erp.fa_post_dividend(jsonb), erp.fa_year_end_preview(uuid, date), erp.fa_year_end(jsonb), erp.fa_post_sale(jsonb),
  erp.fa_schedule(uuid), erp.fa_overview(uuid) to authenticated;
revoke all on function erp.tg_financial_asset_category() from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 9) Asistente de cierre: paso 11 «activos financieros» (antes de las comprobaciones del auditor)
-- ---------------------------------------------------------------------
-- Desde la v0.89.0 el asistente tiene 14 pasos: 11 activos financieros, 12 comprobaciones, 13 Impuesto sobre
-- Sociedades y 14 cierre. Pendiente si un activo vivo no tiene su paso de cierre en el último día del ejercicio
-- (intereses, valor razonable o revisión del deterioro).
CREATE OR REPLACE FUNCTION erp.closing_checklist(p_company uuid, p_year integer)
 RETURNS TABLE(step integer, code text, status text, detail jsonb, screen text)
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
declare
  v_fy    erp.fiscal_years;
  v_type  text := (select case c.tax_territory when 'canary_islands' then 'IGIC' else 'VAT' end from erp.companies c where c.id = p_company);
  v_n     int;
  v_m     int;
  v_txt   text;
begin
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if not found or not erp.can_read(p_company) then return; end if;

  -- 1) Liquidaciones de IVA / IGIC de los cuatro trimestres
  select count(*) into v_n from erp.tax_settlements s
  where s.company_id = p_company and s.year = p_year and s.status = 'posted' and s.tax_type = v_type;
  select count(*) into v_m from erp.invoices i where i.company_id = p_company and i.fiscal_year_id = v_fy.id;
  step := 1; code := 'settlements'; screen := 'settlement';
  status := case when v_n >= 4 then 'done' when v_m = 0 and v_n = 0 then 'na' else 'pending' end;
  detail := jsonb_build_object('settled', v_n, 'tax', v_type); return next;

  -- 2) Periodificaciones del año anterior revertidas
  select count(*) into v_n from erp.accruals a where a.company_id = p_company and a.status = 'active' and a.cutoff_date < v_fy.starting_date;
  step := 2; code := 'accruals_reversed'; screen := 'adjustments';
  status := case when v_n = 0 then 'done' else 'pending' end; detail := jsonb_build_object('pending', v_n); return next;

  -- 3) Amortización del inmovilizado hasta el 31/12
  select count(*), count(*) filter (where erp.asset_depr_at(a.id, v_fy.ending_date) > erp.asset_posted(a.id)) into v_m, v_n
  from erp.fixed_assets a where a.company_id = p_company and a.status = 'active' and a.start_date <= v_fy.ending_date;
  step := 3; code := 'depreciation'; screen := 'assets';
  status := case when v_m = 0 then 'na' when v_n = 0 then 'done' else 'pending' end;
  detail := jsonb_build_object('assets', v_m, 'pending', v_n); return next;

  -- 4) Deterioro del inmovilizado: el valor recuperable lo estima la empresa
  step := 4; code := 'asset_impairment'; screen := 'assets';
  status := case when v_m = 0 then 'na' else 'review' end;
  detail := jsonb_build_object('impaired', (select count(distinct ev.asset_id) from erp.asset_events ev join erp.fixed_assets a on a.id = ev.asset_id
                                            where ev.company_id = p_company and ev.kind = 'impairment' and a.status = 'active')); return next;

  -- 5) Periodificaciones del cierre (las de este año)
  select count(*) into v_n from erp.accruals a where a.company_id = p_company and a.status <> 'cancelled'
    and a.cutoff_date between v_fy.starting_date and v_fy.ending_date;
  step := 5; code := 'accruals'; screen := 'adjustments';
  status := case when v_n > 0 then 'done' else 'review' end; detail := jsonb_build_object('accruals', v_n); return next;

  -- 6) Deterioro de clientes: vencidas hace más de 6 meses sin deterioro, y deterioros de facturas ya cobradas
  select count(*) into v_n from erp.open_items(p_company, v_fy.ending_date) o
  where o.invoice_type = 'sale' and o.pending > 0 and o.due_date + interval '6 months' <= v_fy.ending_date
    and not exists (select 1 from erp.receivable_impairments i where i.invoice_id = o.invoice_id and i.status = 'active');
  select count(*) into v_m from erp.receivable_impairments i join erp.open_items(p_company, v_fy.ending_date) o on o.invoice_id = i.invoice_id
  where i.company_id = p_company and i.status = 'active' and i.method = 'individual' and o.pending <= 0;
  step := 6; code := 'bad_debts'; screen := 'adjustments';
  status := case when v_m > 0 then 'pending' when v_n > 0 then 'review' else 'done' end;
  detail := jsonb_build_object('overdue_6m', v_n, 'collected', v_m); return next;

  -- 7) Provisiones revisadas este año
  select count(*), count(*) filter (where not exists (select 1 from erp.provision_movements m where m.provision_id = pv.id
                                                      and m.movement_date between v_fy.starting_date and v_fy.ending_date))
  into v_m, v_n from erp.provisions pv where pv.company_id = p_company and pv.status = 'active'
    and exists (select 1 from erp.provision_movements m where m.provision_id = pv.id and m.movement_date <= v_fy.ending_date);
  step := 7; code := 'provisions'; screen := 'adjustments';
  status := case when v_m = 0 then 'review' when v_n = 0 then 'done' else 'pending' end;
  detail := jsonb_build_object('active', v_m, 'not_reviewed', v_n); return next;

  -- 8) Inventario del cierre (si hay existencias o compras de aprovisionamientos)
  select count(*) into v_n from erp.inventory_counts c where c.fiscal_year_id = v_fy.id and c.status = 'posted';
  -- v0.37.0 (0048): con cuentas de existencias, falta; sin ellas pero con compras de aprovisionamientos, revisar
  select count(*) into v_m from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting' and g.account_no ~ '^3[0-6]';
  -- v0.83.0 (0122) · AF-108: con el almacén activo, la 31 / 32 la deja el cierre mensual del almacén (post_inventory la
  -- rechaza, AF-105): no cuenta aquí. Sin otras existencias, el paso queda «revisar» (hay compras) o «no aplica».
  if exists (select 1 from erp.stock_settings s where s.company_id = p_company and s.start_date <= v_fy.ending_date) then
    select count(*) into v_m from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting'
      and g.account_no ~ '^3[0-6]' and g.account_no !~ '^3[12]';
  end if;
  step := 8; code := 'inventory'; screen := 'adjustments';
  status := case when v_n > 0 then 'done' when v_m > 0 then 'pending'
                 when exists (select 1 from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id
                              join erp.gl_accounts g on g.id = l.gl_account_id
                              where e.fiscal_year_id = v_fy.id and e.status = 'posted' and g.account_no ~ '^60[0-2]') then 'review'
                 else 'na' end;
  detail := jsonb_build_object('posted', v_n > 0, 'stock_active', exists (select 1 from erp.stock_settings s where s.company_id = p_company and s.start_date <= v_fy.ending_date)); return next;

  -- 9) v0.43.0 · Financiación: intereses devengados y reclasificación a corto de los préstamos vivos (y ninguna cuota
  --    vencida sin contabilizar)
  select count(*) into v_m from erp.loans l where l.company_id = p_company and l.status = 'active' and l.start_date <= v_fy.ending_date;
  step := 9; code := 'financing'; screen := 'financing';
  if v_m = 0 then
    status := 'na'; detail := jsonb_build_object('loans', 0);
  else
    declare pv jsonb := erp.loan_year_end_preview(p_company, v_fy.ending_date);
    begin
      status := case when (pv->>'overdue')::int > 0 or (pv->>'accrual_total')::numeric <> 0 or (pv->>'reclassification_total')::numeric <> 0
                     then 'pending' else 'done' end;
      detail := jsonb_build_object('loans', v_m, 'accrual', pv->'accrual_total', 'reclassification', pv->'reclassification_total', 'overdue', pv->'overdue');
    end;
  end if;
  return next;

  -- 10) v0.44.0 · Subvenciones: la imputación del año de las de capital (después de la amortización, paso 3)
  select count(*) into v_m from erp.grants g where g.company_id = p_company and g.kind = 'capital' and g.status = 'active' and g.grant_date <= v_fy.ending_date;
  step := 10; code := 'grants'; screen := 'grants';
  if v_m = 0 then
    status := 'na'; detail := jsonb_build_object('grants', 0);
  else
    declare gy jsonb := erp.grant_year_end_preview(p_company, v_fy.ending_date);
    begin
      status := case when (gy->>'imputation_total')::numeric > 0 or (gy->>'tax_total')::numeric > 0 or (gy->>'depreciation_pending')::int > 0 then 'pending' else 'done' end;
      detail := jsonb_build_object('grants', v_m, 'imputation', gy->'imputation_total', 'depreciation_pending', gy->'depreciation_pending');
    end;
  end if;
  return next;

  -- 11) v0.89.0 · Activos financieros: intereses por el TIE, valor razonable de los de negociar y deterioro de los de coste
  select count(*), count(*) filter (where not exists (
           select 1 from erp.financial_asset_events e where e.asset_id = a.id and e.event_date = v_fy.ending_date
             and e.kind = case a.category when 'amortized_cost' then 'interest' when 'trading' then 'fair_value' else 'impairment' end))
    into v_m, v_n
  from erp.financial_assets a where a.company_id = p_company and a.status = 'active' and a.purchase_date <= v_fy.ending_date;
  step := 11; code := 'financial_assets'; screen := 'investments';
  status := case when v_m = 0 then 'na' when v_n = 0 then 'done' else 'pending' end;
  detail := jsonb_build_object('assets', v_m, 'pending', v_n); return next;

  -- 12) Comprobaciones del auditor sin avisos ni errores
  select count(*), string_agg(c.code, ', ' order by c.sort) into v_n, v_txt
  from erp.run_audit_checks(p_company, p_year, v_fy.ending_date) c where c.status in ('warning', 'error');
  step := 12; code := 'audit_checks'; screen := 'checks';
  status := case when v_n = 0 then 'done' else 'pending' end; detail := jsonb_build_object('open', v_n, 'codes', v_txt); return next;

  -- 13) v0.41.0 · Impuesto sobre Sociedades (antes de la regularización)
  step := 13; code := 'corporate_tax'; screen := 'corporate_tax';
  status := case when exists (select 1 from erp.corporate_tax_returns r where r.fiscal_year_id = v_fy.id and r.status = 'posted') then 'done'
                 when erp.pre_tax_result(p_company, v_fy.id) = 0 then 'na' else 'pending' end;
  detail := jsonb_build_object('pre_tax_result', erp.pre_tax_result(p_company, v_fy.id)); return next;

  -- 14) Cierre del ejercicio (regularización, cierre y apertura)
  step := 14; code := 'close'; screen := 'closing';
  status := case when v_fy.status = 'closed' then 'done' else 'pending' end;
  detail := jsonb_build_object('fiscal_year_status', v_fy.status); return next;
end $function$
;

-- ---------------------------------------------------------------------
-- 10) El caso «Salsas Laurisilva»: de junio a octubre de 2026 (§3.1 del diseño v0.89.0)
-- ---------------------------------------------------------------------
-- 38. 01-06 · participación del 5 % en una sociedad que no cotiza (coste): 3.000 · 250 D / 572 H
-- 39. 15-06 · dividendo de 120 con cargo a beneficios de 2025 (anteriores a la compra), retención 22,80: reduce la 250
-- 40. 01-07 · bono a 3 años (coste amortizado): nominal 5.000, cupón 3 %, precio 4.750 + costes 50 = 4.800
-- 41. 01-10 · 500 acciones cotizadas para vender pronto (negociar) a 10,00 = 5.000; comisión 15 a la 669
-- 42. 31-12 · el cierre de los activos financieros lo hace quien estudia (intereses 105,73, valor razonable +400,
--     deterioro 280)
create or replace function erp.fa_case_salsas(e uuid)
returns void
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_part uuid;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.financial_assets where company_id = e) then return; end if;
  if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = '57200001') then return; end if;
  v_part := erp.fa_post_purchase(jsonb_build_object('company_id', e, 'code', 'PART-01', 'instrument', 'equity', 'category', 'cost',
    'name', 'Participación del 5 % en Envases Ficticios del Teide, S. L. (no cotiza)',
    'purchase_date', '2026-06-01', 'price', 3000, 'costs', 0, 'cash_account_no', '57200001'));
  perform erp.case_mark(e, 38);
  perform erp.fa_post_dividend(jsonb_build_object('asset_id', v_part, 'date', '2026-06-15', 'amount', 120, 'withholding_pct', 19,
    'pre_acquisition', true, 'profits_year', 2025, 'cash_account_no', '57200001'));
  perform erp.case_mark(e, 39);
  perform erp.fa_post_purchase(jsonb_build_object('company_id', e, 'code', 'BONO-29', 'instrument', 'debt', 'category', 'amortized_cost',
    'name', 'Bono a 3 años de Energía Ficticia del Atlántico, S. A.',
    'purchase_date', '2026-07-01', 'price', 4750, 'costs', 50, 'nominal', 5000, 'coupon_rate', 3, 'maturity_date', '2029-06-30',
    'cash_account_no', '57200001'));
  perform erp.case_mark(e, 40);
  perform erp.fa_post_purchase(jsonb_build_object('company_id', e, 'code', 'ACC-01', 'instrument', 'equity', 'category', 'trading',
    'name', 'Acciones de Puertos Ficticios de Canarias, S. A. (cotizan)',
    'purchase_date', '2026-10-01', 'quantity', 500, 'unit_price', 10, 'costs', 15, 'cash_account_no', '57200001'));
  perform erp.case_mark(e, 41);
end $$;
revoke all on function erp.fa_case_salsas(uuid) from public, anon;
grant execute on function erp.fa_case_salsas(uuid) to authenticated;

-- 0128 · el caso, al final del pronóstico: las inversiones financieras de junio a octubre
create or replace function erp.forecast_case_salsas(e uuid)
returns void
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare cli1 uuid; cli2 uuid;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.customer_orders where company_id = e) then return; end if;
  if not exists (select 1 from erp.cost_products where company_id = e and code = 'R') then return; end if;
  select id into cli1 from erp.business_partners where company_id = e and name = 'Supermercados Ficticios Isleños SL';
  select id into cli2 from erp.business_partners where company_id = e and name = 'Tienda Gourmet Ficticia SL';
  perform erp.case_invoice(e, 'sale', cli1, '2026-05-06', null, 'Mojos · mayo (1)',
    '[{"account_no": "70100001", "amount": 7200, "tax_code": "IGIC7", "description": "Mojo rojo · 120 cajas", "product": "R", "quantity": 120},
      {"account_no": "70100001", "amount": 4960, "tax_code": "IGIC7", "description": "Mojo verde · 80 cajas", "product": "V", "quantity": 80}]');
  perform erp.case_invoice(e, 'sale', cli2, '2026-05-08', null, 'Mojo picón · mayo (1)',
    '[{"account_no": "70100001", "amount": 3150, "tax_code": "IGIC7", "description": "Mojo picón · 45 cajas", "product": "P", "quantity": 45}]');
  perform erp.case_invoice(e, 'sale', cli1, '2026-05-13', null, 'Mojos · mayo (2)',
    '[{"account_no": "70100001", "amount": 5400, "tax_code": "IGIC7", "description": "Mojo rojo · 90 cajas", "product": "R", "quantity": 90},
      {"account_no": "70100001", "amount": 3410, "tax_code": "IGIC7", "description": "Mojo verde · 55 cajas", "product": "V", "quantity": 55}]');
  perform erp.case_mark(e, 34);
  perform erp.save_customer_order(jsonb_build_object('company_id', e, 'order_no', 'PED-0518', 'partner_id', cli1, 'product', 'R',
    'boxes', 120, 'price', 60, 'delivery_date', '2026-05-22', 'note', 'Confirmado por correo (ficticio)'));
  perform erp.save_customer_order(jsonb_build_object('company_id', e, 'order_no', 'PED-0518', 'partner_id', cli1, 'product', 'V',
    'boxes', 90, 'price', 62, 'delivery_date', '2026-05-22', 'note', 'Confirmado por correo (ficticio)'));
  perform erp.save_customer_order(jsonb_build_object('company_id', e, 'order_no', 'PED-0521', 'partner_id', cli2, 'product', 'P',
    'boxes', 40, 'price', 70, 'delivery_date', '2026-05-27', 'note', 'Confirmado por teléfono (ficticio)'));
  perform erp.save_fixed_contract(jsonb_build_object('company_id', e, 'concept', 'Seguro de la fábrica', 'concept_en', 'Factory insurance',
    'scope', 'factory', 'account', '625', 'amount', 450, 'start_date', '2026-01-01'));
  perform erp.save_fixed_contract(jsonb_build_object('company_id', e, 'concept', 'Gestoría', 'concept_en', 'Accounting advisory',
    'scope', 'admin', 'account', '623', 'amount', 300, 'start_date', '2026-01-01'));
  -- Las horas de mayo: las mismas que abril (la nómina en borrador las usa)
  insert into erp.payroll_hours (company_id, employee_id, period, center_id, normal_hours, extra_hours, overtime_kind)
  select h.company_id, h.employee_id, date '2026-05-31', h.center_id, h.normal_hours, h.extra_hours, h.overtime_kind
  from erp.payroll_hours h where h.company_id = e and h.period = date '2026-04-30'
    and not exists (select 1 from erp.payroll_hours x where x.company_id = e and x.period = date '2026-05-31');
  insert into erp.forecast_settings (company_id, cutoff_date) values (e, date '2026-05-15') on conflict (company_id) do nothing;
  perform erp.case_mark(e, 35);
  -- v0.87.0 · 36 y 37. La foto del 15 de mayo y el cierre real de mayo (§3.1 del diseño v0.87.0)
  perform erp.forecast_close_case_salsas(e);
  -- v0.89.0 · 38 a 41. Las inversiones financieras de junio a octubre (§3.1 del diseño v0.89.0)
  perform erp.fa_case_salsas(e);
end $$;
revoke all on function erp.forecast_case_salsas(uuid) from public, anon;
grant execute on function erp.forecast_case_salsas(uuid) to authenticated;

insert into erp.case_steps (case_key, n, phase, date_label, date_label_en, title, title_en, entry, why, why_en, screen, checklist_code) values
('salsas_laurisilva', 38, 'year', '1 de junio', '1 June', 'Una participación que no cotiza (coste)', 'An unlisted shareholding (cost)',
 '250 a 572 · 3.000,00',
 'La empresa compra el 5 % de una sociedad que no cotiza. No hay precio de mercado fiable, así que va a la categoría «coste»: se queda a lo que costó, menos el deterioro si lo hay.',
 'The company buys 5 % of an unlisted company. There is no reliable market price, so it goes to the «cost» category: it stays at what it cost, less any impairment.', 'investments', null),
('salsas_laurisilva', 39, 'year', '15 de junio', '15 June', 'Un dividendo que no es ingreso', 'A dividend that is not income',
 '572 y 473 a 250 · 120,00',
 'La sociedad reparte 120 € de beneficios de 2025, de antes de la compra. Eso es devolver parte de lo que pagamos: reduce la inversión (250) y no pasa por la 760. Retención del 19 % (22,80) a la 473.',
 'The company pays out €120 of 2025 profits, earned before the purchase. That is giving back part of what we paid: it reduces the investment (250) and does not go to 760. 19 % withholding (22.80) to 473.', 'investments', null),
('salsas_laurisilva', 40, 'year', '1 de julio', '1 July', 'Un bono hasta el vencimiento (coste amortizado)', 'A bond held to maturity (amortised cost)',
 '251 a 572 · 4.800,00',
 'Bono de 5.000 de nominal, cupón del 3 % cada 30 de junio y vencimiento en 2029. Se paga 4.750 más 50 de costes: 4.800. Como se compró por debajo del nominal, da más que su cupón: el tipo de interés efectivo es el 4,4538 %.',
 'A bond with a nominal of 5,000, a 3 % coupon every 30 June, maturing in 2029. It costs 4,750 plus 50 of costs: 4,800. As it was bought below par, it yields more than its coupon: the effective interest rate is 4.4538 %.', 'investments', null),
('salsas_laurisilva', 41, 'year', '1 de octubre', '1 October', 'Acciones para vender pronto (negociar)', 'Shares to sell soon (trading)',
 '540 y 669 a 572 · 5.015,00',
 '500 acciones cotizadas a 10,00 €. Se compran para vender pronto: van a valor razonable. La comisión de 15 € no se suma a la inversión: es un gasto (669).',
 '500 listed shares at €10.00. They are bought to sell soon: they go at fair value. The €15 commission is not added to the investment: it is an expense (669).', 'investments', null),
('salsas_laurisilva', 42, 'closing', '31 de diciembre', '31 December', 'Cierre de las inversiones financieras', 'Year-end of the financial investments',
 '546 y 251 a 761 · 105,73 · 540 a 763 · 400,00 · 696 a 2960 · 280,00',
 'Al cierre, cada caja se valora a su manera: el bono devenga medio año de interés al tipo efectivo (105,73, de los que 75,00 son cupón); las acciones cotizan a 10,80 (+400); y la participación vale 2.600 cuando en libros está a 2.880: deterioro de 280.',
 'At year end, each box is measured its own way: the bond accrues half a year of interest at the effective rate (105.73, of which 75.00 is coupon); the shares trade at 10.80 (+400); and the shareholding is worth 2,600 while its book value is 2,880: an impairment of 280.', 'investments', 'financial_assets')
on conflict (case_key, n) do update set phase = excluded.phase, date_label = excluded.date_label, date_label_en = excluded.date_label_en,
  title = excluded.title, title_en = excluded.title_en, entry = excluded.entry, why = excluded.why, why_en = excluded.why_en,
  screen = excluded.screen, checklist_code = excluded.checklist_code;

update erp.cases set
  description = description || ' De junio a octubre, la empresa invierte su caja: una participación que no cotiza (coste), un bono hasta el vencimiento (coste amortizado) y acciones para vender pronto (negociar).',
  description_en = description_en || ' From June to October, the company invests its cash: an unlisted shareholding (cost), a bond held to maturity (amortised cost) and shares to sell soon (trading).'
where key = 'salsas_laurisilva' and description not like '%De junio a octubre%';

-- ---------------------------------------------------------------------
-- 11) Las empresas del caso que ya existen: las inversiones de junio a octubre, en nombre de su administrador
-- ---------------------------------------------------------------------
do $$ declare e uuid; v_admin uuid; begin
  for e in select co.id from erp.companies co where co.case_key = 'salsas_laurisilva' loop
    if exists (select 1 from erp.customer_orders o where o.company_id = e and o.order_no = 'PED-0518')
       and not exists (select 1 from erp.financial_assets a where a.company_id = e) then
      select cu.user_id into v_admin from erp.company_users cu where cu.company_id = e and cu.role = 'admin' order by cu.user_id limit 1;
      if v_admin is not null then
        perform set_config('request.jwt.claim.sub', v_admin::text, true);
        perform erp.fa_case_salsas(e);
        perform set_config('request.jwt.claim.sub', '', true);
      end if;
    end if;
  end loop;
end $$;
