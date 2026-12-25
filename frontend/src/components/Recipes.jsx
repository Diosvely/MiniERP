import { useState } from 'react'
import { useI18n } from '../i18n'
import { money } from '../format'
import { monthLabel } from '../costs'
import { useNotice } from '../notice'
import { companyPath } from '../router'
import { supabase } from '../supabase'
import { canWriteIn, pctText, useRpc } from '../retailKit'
import { addDay, qty, toNumber } from '../daily'
import { USAGE, consumed, emptyLine, fine, formCost, recipeForm, recipeOk, recipePayload, usageForm, usageOk, usagePayload, varianceCauses } from '../recipes'
import { Confirm, Figure } from './Retail'
import { Broken, Label } from './Today'
import Cascade from './Cascade'
import Link from './Link'
import Loading from './Loading'

// v1.6.0 · «ESCANDALLOS» (ADR 0117): cuánto debería costar un servicio, componente a componente, y por qué un mes costó otra cosa.
// Se llega desde el coste de la comida en Hoy y desde la ficha del hotel (recipes/2026-07). Todo lo calcula SQL
// (erp.recipes_month y erp.recipe_variance, 0142). Es gestión: no crea asientos.
const nameOf = (x, language) => (language === 'en' && x.name_en) || x.name
const signed = (v, language) => `${Number(v) > 0 ? '+' : Number(v) < 0 ? '−' : ''}${money(Math.abs(v), language)} €`
const UNITS = ['portion', 'person_day', 'menu', 'piece']

export default function Recipes({ company, readOnly, month: asked }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [month, setMonth] = useState(/^\d{4}-\d{2}$/.test(asked ?? '') ? `${asked}-01` : null)
  const [round, setRound] = useState(0)
  const [chosen, setChosen] = useState(null)
  const [form, setForm] = useState(null)        // { kind: 'recipe' | 'usage' | 'remove', … }
  const [busy, setBusy] = useState(false)
  const { data, error, loaded } = useRpc('recipes_month', { p_company: company.id, p_month: month }, [company.id, month, round])
  if (error === 'dbMissing') return <section className="tarjeta ancho"><h2>{t('esc.title')}</h2><p>{t('esc.dbMissing')}</p></section>
  if (error) return <Broken title={t('esc.title')} error={error} company={company} />
  if (!loaded) return <Loading />
  const canWrite = canWriteIn(company, readOnly), [y, m] = data.month.split('-').map(Number), when = monthLabel(y, m, language)
  const r = data.recipes.find((x) => x.id === chosen) ?? data.recipes[0]
  const close = () => setForm(null)
  const go = (n) => { close(); setMonth(`${addDay(data.month, n < 0 ? -1 : 31).slice(0, 7)}-01`) }
  async function send(fn, args, title) {
    setBusy(true)
    const { data: done, error: failed } = await supabase.rpc(fn, args)
    setBusy(false)
    if (failed) return notice.error(failed, { company })
    notice.success({ title, lines: [t('dd.noEntries')] })
    if (fn === 'save_recipe') setChosen(done.id)
    close(); setRound((n) => n + 1)
  }
  return (
    <>
      <section className="tarjeta ancho">
        <div className="escandallo-cabecera">
          <div><h2>{t('esc.title')}</h2><p className="ayuda">{t('esc.help')}</p></div>
          <div className="fila dia-elegido no-imprimir">
            <button type="button" className="secundario" aria-label={t('wf.previous')} onClick={() => go(-1)}>‹</button>
            <strong className="plantilla-mes">{when}</strong>
            <button type="button" className="secundario" aria-label={t('wf.next')} onClick={() => go(1)}>›</button>
          </div>
        </div>
        <Label />
        {data.recipes.length > 1 && <div className="pestanas no-imprimir" role="tablist">{data.recipes.map((x) => (
          <button key={x.id} type="button" role="tab" aria-selected={x.id === r.id} className={x.id === r.id ? 'activa' : ''} onClick={() => { close(); setChosen(x.id) }}>{nameOf(x, language)}</button>))}</div>}
        {!r && <p>{t('esc.none')}</p>}
        {r && <Summary r={r} when={when} />}
        {canWrite && !form && <div className="fila no-imprimir">
          {r && <button type="button" className="boton-corto" onClick={() => setForm({ kind: 'usage', ...usageForm(r) })}>{t(r.has_usage ? 'esc.changeUsage' : 'esc.addUsage')}</button>}
          {r && <button type="button" className="secundario boton-corto" onClick={() => setForm({ kind: 'recipe', ...recipeForm(r) })}>{t('esc.change')}</button>}
          <button type="button" className="secundario boton-corto" onClick={() => setForm({ kind: 'recipe', ...recipeForm(null) })}>{t('esc.add')}</button>
          {r && <button type="button" className="enlace" onClick={() => setForm({ kind: 'remove' })}>{t('wf.remove')}</button>}
        </div>}
        {form?.kind === 'remove' && <Confirm busy={busy} label={t('wf.remove')} text={t('esc.removeConfirm').replace('{n}', nameOf(r, language))} onCancel={close} onOk={() => send('delete_recipe', { p_recipe: r.id }, t('esc.removed'))} />}
      </section>
      {form?.kind === 'recipe' && <RecipeForm key={form.id ?? 'nuevo'} form={form} setForm={setForm} data={data} busy={busy} onCancel={close} onSave={() => send('save_recipe', { p: recipePayload(company.id, form) }, t('esc.saved'))} />}
      {form?.kind === 'usage' && <UsageForm r={r} form={form} setForm={setForm} when={when} busy={busy} onCancel={close} onSave={() => send('save_recipe_usage', { p: usagePayload(company.id, r, data.month, form) }, t('esc.usageSaved'))} />}
      {r && !form && <Components r={r} when={when} />}
      {r?.count && r.has_usage && <Unexplained r={r} when={when} company={company} />}
    </>
  )
}

// Lo previsto, lo real y la diferencia, con su cascada
function Summary({ r, when }) {
  const { t, language } = useI18n()
  const eur = (v) => `${money(v, language)} €`, per = t(`esc.per.${r.service_unit}`), over = Number(r.variance)
  if (!r.has_usage) return (
    <>
      <h3>{nameOf(r, language)}</h3>
      <div className="comercio-cifras">
        <Figure label={t('esc.standard')} value={eur(r.unit_cost)} help={per} />
        {r.units != null && <Figure label={t(`esc.served.${r.service_unit}`)} value={qty(r.units, language)} help={when} />}
        {r.units != null && <Figure label={t('esc.shouldCost')} value={eur(r.standard)} help={t('esc.shouldHelp')} />}
      </div>
      <p className="aviso-suave">{t('esc.noUsage').replace('{m}', when)}</p>
    </>)
  const causes = varianceCauses(r.lines).map((c) => ({ cause: 'recipe', label: `${c.line.line_id}-${c.kind}`, amount: c.amount, title: nameOf(c.line, language), sub: t(`esc.sub.${c.kind}`),
    help: t(`esc.causeHelp.${c.kind}`).replace('{a}', c.kind === 'quantity' ? fine(c.line.unit_real_qty, language) : eur(c.line.real_price)).replace('{b}', c.kind === 'quantity' ? fine(c.line.quantity / (c.line.yield_pct / 100), language) : eur(c.line.standard_price))
      .replaceAll('{u}', t(`esc.unit.${c.line.unit}`)).replace('{p}', per) }))
  return (
    <>
      <h3>{nameOf(r, language)}</h3>
      <div className="comercio-cifras">
        <Figure label={t('esc.standard')} value={eur(r.unit_standard)} help={per} />
        <Figure label={t('esc.realUnit')} value={eur(r.unit_real)} help={per} tone={over > 0 ? 'mal' : ''} />
        <Figure label={t(`esc.served.${r.service_unit}`)} value={qty(r.units, language)} help={when} />
        <Figure label={t('esc.variance')} value={signed(over, language)} help={t(over > 0 ? 'esc.over' : over < 0 ? 'esc.under' : 'esc.same')} tone={over > 0 ? 'mal' : ''} />
      </div>
      <p className="leccion">{t(over > 0 ? 'esc.sayOver' : over < 0 ? 'esc.sayUnder' : 'esc.saySame').replace('{m}', when).replace('{s}', eur(r.standard)).replace('{r}', eur(r.real)).replace('{v}', eur(Math.abs(over)))
        .replace('{q}', signed(r.quantity_variance, language)).replace('{p}', signed(r.price_variance, language))}</p>
      {causes.length > 0 && <Cascade metric={{ metric: 'recipe', unit: 'eur', direction: 'down', causes }} title={nameOf(r, language)} id="cascada-escandallo" intro={t('esc.cascadeHelp')} />}
    </>
  )
}

function Components({ r, when }) {
  const { t, language } = useI18n()
  const eur = (v) => (v == null ? '—' : `${money(v, language)} €`), real = r.has_usage
  return (
    <section className="tarjeta ancho">
      <h2>{t('esc.componentsTitle')}</h2>
      <p className="ayuda">{t('esc.formula')}</p>
      <div className="tabla-ancha"><table className="tabla escandallo-componentes">
        <thead><tr><th>{t('esc.col.component')}</th><th className="num no-movil">{t('esc.col.quantity')}</th><th className="num no-movil">{t('esc.col.price')}</th><th className="num no-movil">{t('esc.col.yield')}</th><th className="num">{t('esc.col.cost')}</th>
          {real && <><th className="num no-movil">{t('esc.col.realQty')}</th><th className="num no-movil">{t('esc.col.realPrice')}</th><th className="num">{t('esc.col.realCost')}</th><th className="num">{t('esc.col.total')}</th></>}</tr></thead>
        <tbody>{r.lines.map((l) => (
          <tr key={l.line_id}><th scope="row">{nameOf(l, language)}</th><td className="num no-movil">{fine(l.quantity, language)} {t(`esc.unit.${l.unit}`)}</td><td className="num no-movil">{eur(l.standard_price)}</td><td className="num no-movil">{pctText(l.yield_pct, language)}</td><td className="num">{fine(l.unit_standard, language)} €</td>
            {real && <><td className="num no-movil">{fine(l.unit_real_qty, language)} {t(`esc.unit.${l.unit}`)}</td><td className="num no-movil">{eur(l.real_price)}</td><td className="num">{fine(l.unit_real, language)} €</td><td className={`num ${Number(l.total) > 0 ? 'mal' : ''}`}>{signed(l.total, language)}</td></>}</tr>))}</tbody>
        <tfoot><tr className="total"><th scope="row">{t('rt.col.total')}</th><td className="no-movil" /><td className="no-movil" /><td className="no-movil" /><td className="num">{eur(real ? r.unit_standard : r.unit_cost)}</td>
          {real && <><td className="no-movil" /><td className="no-movil" /><td className="num">{eur(r.unit_real)}</td><td className="num">{signed(r.variance, language)}</td></>}</tr></tfoot>
      </table></div>
      {real && <p className="ayuda">{t('esc.tableHelp').replace('{u}', qty(r.units, language)).replace('{m}', when)}</p>}
    </section>
  )
}

// Lo que el escandallo no explica del sobrecoste de la familia, y de dónde sale
function Unexplained({ r, when, company }) {
  const { t, language } = useI18n()
  const c = r.count, eur = (v) => `${money(v, language)} €`, family = nameOf(c, language), bridge = c.recipe_over_target != null
  const rows = [['overspend', c.overspend, 'total'], ['explained', c.explained], ['rest', c.rest, 'total'], ...(bridge ? [['overTarget', c.recipe_over_target, 'dentro'], ['others', c.other_services, 'dentro']] : [])]
  return (
    <section className="tarjeta ancho">
      <h2>{t('esc.rest.title')}</h2>
      <p>{t('esc.rest.count').replace('{f}', family).replace('{m}', when).replace('{r}', eur(c.real_cost)).replace('{o}', eur(c.target_cost)).replace('{p}', pctText(c.target_margin, language))}</p>
      <table className="tabla salida-tabla escandallo-resto"><tbody>{rows.map(([k, v, cls]) => (
        <tr key={k} className={cls ?? ''}><th scope="row">{t(`esc.rest.${k}`)}</th><td className="num">{signed(v, language)}</td></tr>))}</tbody></table>
      <p className="aviso-suave">{t('esc.rest.say').replace('{v}', eur(Math.abs(c.rest)))}{bridge && ` ${t(Number(c.other_services) <= 0 ? 'esc.rest.why' : 'esc.rest.whyMore').replace('{s}', eur(c.package_sales)).replace('{t}', eur(c.recipe_over_target)).replace('{o}', eur(Math.abs(c.other_services)))}`}</p>
      <p className="no-imprimir"><Link to={companyPath(company.id, 'retail_margin')}>{t('esc.rest.go')}</Link></p>
    </section>
  )
}

function Buttons({ ok, busy, text, onCancel, onSave }) {
  const { t } = useI18n()
  const [confirming, setConfirming] = useState(false)
  if (confirming) return <Confirm busy={busy} label={t('wf.save')} text={text} onCancel={() => setConfirming(false)} onOk={onSave} />
  return <div className="fila"><button type="button" className="boton-corto" disabled={!ok} onClick={() => setConfirming(true)}>{t('wf.save')}</button><button type="button" className="secundario boton-corto" onClick={onCancel}>{t('cancel')}</button></div>
}

function RecipeForm({ form, setForm, data, busy, onCancel, onSave }) {
  const { t, language } = useI18n()
  const put = (k) => (e) => setForm({ ...form, [k]: e.target.value })
  const line = (i, k, v) => setForm({ ...form, lines: form.lines.map((l, n) => (n === i ? { ...l, [k]: v } : l)) })
  const field = (i, k) => <label key={k}>{t(`esc.f.${k}`)}<input inputMode={k === 'name' ? undefined : 'decimal'} maxLength={k === 'name' ? 80 : 14} value={form.lines[i][k]} aria-invalid={form.lines[i][k] !== '' && k !== 'name' && !(toNumber(form.lines[i][k]) >= 0)} onChange={(e) => line(i, k, e.target.value)} /></label>
  return (
    <section className="tarjeta ancho">
      <h2>{form.id ? t('esc.changeTitle').replace('{n}', form.name) : t('esc.add')}</h2>
      <div className="parte-campos">
        <label>{t('esc.f.code')}<input value={form.code} maxLength={8} onChange={put('code')} /></label>
        <label>{t('esc.f.name')}<input value={form.name} maxLength={80} onChange={put('name')} /></label>
        <label>{t('esc.f.service_unit')}<select value={form.service_unit} onChange={put('service_unit')}>{UNITS.map((u) => <option key={u} value={u}>{t(`esc.service.${u}`)}</option>)}</select></label>
        {data.families.length > 0 && <label>{t('esc.f.family')}<select value={form.family} onChange={put('family')}><option value="">{t('esc.noFamily')}</option>{data.families.map((f) => <option key={f.code} value={f.code}>{nameOf(f, language)}</option>)}</select></label>}
        {data.bundles.length > 0 && <label>{t('esc.f.bundle')}<select value={form.bundle} onChange={put('bundle')}><option value="">{t('esc.noBundle')}</option>{data.bundles.map((b) => <option key={b.code} value={b.code}>{nameOf(b, language)}</option>)}</select></label>}
        {form.bundle && <label>{t('esc.f.people')}<input inputMode="decimal" value={form.people} onChange={put('people')} /></label>}
      </div>
      <p className="ayuda">{t('esc.formHelp')}</p>
      <div className="escandallo-lineas">{form.lines.map((l, i) => (
        <fieldset key={l.id ?? `n${i}`}><legend>{l.name || t('esc.newLine')}</legend>
          <div className="parte-campos">
            {field(i, 'name')}
            <label>{t('esc.f.kind')}<select value={l.kind} onChange={(e) => line(i, 'kind', e.target.value)}>{['food', 'drink', 'other'].map((k) => <option key={k} value={k}>{t(`esc.kind.${k}`)}</option>)}</select></label>
            <label>{t('esc.f.unit')}<select value={l.unit} onChange={(e) => line(i, 'unit', e.target.value)}>{['kg', 'l', 'unit'].map((k) => <option key={k} value={k}>{t(`esc.unitName.${k}`)}</option>)}</select></label>
            {['quantity', 'price', 'yieldPct'].map((k) => field(i, k))}
          </div>
          {form.lines.length > 1 && <button type="button" className="enlace" onClick={() => setForm({ ...form, lines: form.lines.filter((_, n) => n !== i) })}>{t('esc.removeLine')}</button>}
        </fieldset>))}</div>
      <div className="fila"><button type="button" className="secundario boton-corto" onClick={() => setForm({ ...form, lines: [...form.lines, emptyLine()] })}>{t('esc.addLine')}</button></div>
      <p className="leccion">{t('esc.cost').replace('{c}', `${money(formCost(form), language)} €`).replace('{p}', t(`esc.per.${form.service_unit}`))}</p>
      <Buttons ok={recipeOk(form)} busy={busy} text={t('esc.confirm')} onCancel={onCancel} onSave={onSave} />
    </section>
  )
}

function UsageForm({ r, form, setForm, when, busy, onCancel, onSave }) {
  const { t, language } = useI18n()
  const put = (i, k, v) => setForm({ ...form, lines: form.lines.map((l, n) => (n === i ? { ...l, [k]: v } : l)) })
  return (
    <section className="tarjeta ancho">
      <h2>{t('esc.usageTitle').replace('{n}', nameOf(r, language)).replace('{m}', when)}</h2>
      <p className="ayuda">{t(r.family ? 'esc.usageHelpCount' : 'esc.usageHelp')}</p>
      <div className="parte-campos"><label>{t(`esc.served.${r.service_unit}`)}<input inputMode="decimal" value={form.units} placeholder={r.bundle && r.units != null ? qty(r.units, language) : ''} onChange={(e) => setForm({ ...form, units: e.target.value })} />{r.bundle && <small>{t('esc.fromStays')}</small>}</label></div>
      <div className="escandallo-lineas">{form.lines.map((l, i) => {
        const used = consumed(l)
        return (
          <fieldset key={l.line_id}><legend>{nameOf(l.line, language)}</legend>
            <div className="parte-campos">{USAGE.map((k) => (
              <label key={k}>{t(`esc.f.${k}`).replace('{u}', t(`esc.unit.${l.line.unit}`))}<input inputMode="decimal" value={l[k]} aria-invalid={!(toNumber(l[k]) >= 0)} onChange={(e) => put(i, k, e.target.value)} /></label>))}</div>
            <p className={used < 0 ? 'aviso' : 'ayuda'}>{Number.isNaN(used) ? t('esc.badNumber') : used < 0 ? t('esc.negative') : t('esc.used').replace('{q}', fine(used, language)).replace('{u}', t(`esc.unit.${l.line.unit}`))}</p>
          </fieldset>)
      })}</div>
      <Buttons ok={usageOk(form, !r.bundle)} busy={busy} text={t('esc.usageConfirm').replace('{m}', when)} onCancel={onCancel} onSave={onSave} />
    </section>
  )
}
