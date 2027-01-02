import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { fetchAll } from '../paging'
import { useI18n } from '../i18n'
import { useNotice } from '../notice'
import { workDate } from '../workDate'
import DateField from './DateField'
import { accountName, money, shortDate, taxLabel } from '../format'
import Link from './Link'
import { companyPath } from '../router'
import ErrorBox from './ErrorBox'
import UnbilledSales from './UnbilledSales'
import CreditMemoPeriod from './CreditMemoPeriod'
import { byReception } from '../creditMemo'
import { creditChoices, creditTarget } from '../assets'
import { materialChoices, materialMissing, materialTarget, purchaseAccountOf } from '../stock'
import { nameOf, quantity as qtyText } from '../costs'
import { CURRENCIES, advanceAmount, fcText, parseRate, rateText } from '../fx'
import { RELATIONS, amountOf, relatedSplit } from '../restatements'
import { euNature, euNotices, euSupplyDate, isEu, proposedFor } from '../euTrade'

const emptyLine = () => ({ account_no: '', amount: '', tax_code: '', description: '' })
// Cuentas que REDUCEN la factura (regla del lado): devoluciones, rappels y pronto pago
const REDUCING = ['606', '608', '609', '706', '708', '709']
const cents = (v) => Math.round((parseFloat(String(v).replace(',', '.')) || 0) * 100)

// Registro de una factura recibida (purchase) o emitida (sale), como el de una gestoría
export default function InvoiceForm({ company, invoiceType, invoices, onPosted }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const emptyHeader = () => ({
    document_kind: 'invoice', partner_id: '', external_document_no: '', invoice_date: workDate(company),
    posting_date: '', description: '', corrected_invoice_id: '', corrected_reference: '', withholding_code: '', is_advance: false,
    currency_code: 'EUR', fx_rate: '',   // v0.91.0 · moneda extranjera (ADR 0102)
    retention_pct: '', retention_due_date: '', contract_id: '',   // v0.95.0 · retención de garantía (ADR 0106)
    related_party: false, relation: 'shareholder_company', fair_value: '',   // v0.98.0 · parte vinculada (ADR 0109)
    correction_cause: '', received_on: '',   // v1.21.6 · rectificativa recibida (ADR 0137)
    advance_for: '',   // v1.21.8 · anticipo a otro país de la UE: de bienes o de servicios (ADR 0139)
    operation_date: '',   // v1.21.3 · cuándo se entregó o se cobró el anticipo (ADR 0134); vacía = la de la factura
  })
  const [header, setHeader] = useState(emptyHeader())
  const [lines, setLines] = useState([emptyLine()])
  const [partners, setPartners] = useState([])
  const [allAccounts, setAllAccounts] = useState([])
  const [advances, setAdvances] = useState([])     // v0.62.0: anticipos del tercero pendientes de descontar
  const [taxes, setTaxes] = useState([])
  const [withholdings, setWithholdings] = useState([])
  const [contracts, setContracts] = useState([])   // v0.95.0: contratos abiertos (una subcontrata puede ser de uno)
  const [outlays, setOutlays] = useState([])       // v0.96.0: suplidos pagados por clientes y aún sin pedir (ADR 0107)
  const [outlay, setOutlay] = useState('')
  const [relatedParties, setRelatedParties] = useState([])   // v0.98.0: quién está marcado como parte vinculada
  const [proposal, setProposal] = useState('')   // v1.8.0: el impuesto propuesto a quien es de fuera (va aquí: se vacía al cambiar de tipo de factura)
  const [preview, setPreview] = useState(null)
  const [error, setError] = useState('')
  const [message, setMessage] = useState('')
  const [busy, setBusy] = useState(false)

  const purchase = invoiceType === 'purchase'

  // v0.88.0 · otra empresa u otro tipo de factura: el formulario se vacía al pintar (estado derivado, sin efecto)
  const formFor = `${company.id}/${invoiceType}`
  const [formForBefore, setFormForBefore] = useState(formFor)
  if (formFor !== formForBefore) {
    setFormForBefore(formFor)
    setHeader(emptyHeader()); setLines([emptyLine()]); setProposal(''); setOutlay(''); setPreview(null); setError(''); setMessage('')
  }

  useEffect(() => {
    const types = purchase ? ['vendor', 'creditor'] : ['customer', 'debtor']
    // Compras: cuentas de gastos (6) e inmovilizado (2) · Ventas: ingresos (7)
    const groups = purchase ? ['6', '2'] : ['7']
    Promise.all([
      supabase.from('v_partners').select('id, name, partner_type, account_no, blocked, tax_territory, equivalence_surcharge, withholding_code, vat_registration_no')
        .eq('company_id', company.id).in('partner_type', types).order('name'),
      fetchAll(() => supabase.from('gl_accounts').select('id, account_no, name, name_en, template_account')
        .eq('company_id', company.id).eq('account_type', 'posting').order('account_no')),
      supabase.from('v_tax_setup').select('tax_code, tax_type, rate_pct, rate_category, equivalence_surcharge_pct, description, description_en, blocked')
        .eq('company_id', company.id).eq('blocked', false).order('tax_type').order('rate_pct', { ascending: false }),
      supabase.from('tax_codes').select('code, exemption_key'),
      supabase.from('v_withholding_setup').select('withholding_code, rate_pct, description, description_en, blocked')
        .eq('company_id', company.id).eq('blocked', false).order('rate_pct'),
    ]).then(([p, a, x, k, w]) => {
      const failed = p.error || a.error || x.error || k.error || w.error
      if (failed) return setError(failed.message)
      setPartners(p.data.filter((r) => !r.blocked))
      // v0.42.0: en las recibidas, también la 113 (gastos de constitución o de ampliación de capital, contra reservas)
      setAllAccounts(a.data.map((r) => ({ ...r, normal: groups.includes(r.account_no[0]) || (purchase && r.account_no.startsWith('113')) })))
      // Primero los tipos con cuota (de mayor a menor) y después las operaciones sin cuota con su causa
      const keys = Object.fromEntries(k.data.map((c) => [c.code, c.exemption_key]))
      // la venta con inversión del sujeto pasivo solo sirve en las emitidas (0134)
      setTaxes(x.data.filter((r) => !purchase || r.rate_category !== 'reverse_charge_sale').map((r) => ({ ...r, exemption_key: keys[r.tax_code] })))
      setWithholdings(w.data)
    })
  }, [company.id, invoiceType, purchase])

  // Si la 0134 aún no está en Supabase, el formulario funciona igual, solo que sin contratos
  useEffect(() => {
    if (!purchase) return
    supabase.from('contracts').select('id, code, name, name_en').eq('company_id', company.id).eq('status', 'open').order('code').then(({ data }) => setContracts(data ?? []))
  }, [company.id, purchase])

  useEffect(() => {
    if (!header.partner_id) return
    supabase.rpc('pending_advances', { p_company: company.id, p_partner: header.partner_id, p_type: invoiceType })
      .then(({ data }) => setAdvances(data ?? []))
  }, [header.partner_id, company.id, invoiceType])
  // v1.21.8 · los anticipos de bienes a otro país de la UE, que se declaran con la entrega (sin la 0163 en Supabase, ninguno)
  const [waiting, setWaiting] = useState([])
  useEffect(() => {
    if (!header.partner_id) return undefined
    let alive = true
    supabase.from('invoices').select('id').eq('company_id', company.id).eq('partner_id', header.partner_id).eq('advance_for', 'goods')
      .then(({ data }) => { if (alive) setWaiting((data ?? []).map((x) => x.id)) })
    return () => { alive = false }
  }, [header.partner_id, company.id, message])
  // v1.8.0 · el impuesto que se propone al comprar a alguien de fuera de Canarias (ADR 0119). Solo rellena las líneas sin tipo: se puede cambiar
  useEffect(() => {
    if (!purchase || !header.partner_id) return undefined
    let alive = true
    supabase.rpc('proposed_tax_code', { p_company: company.id, p_partner: header.partner_id, p_type: 'purchase' }).then(({ data }) => {
      if (!alive || !data) return
      setProposal(data)
      setLines((prev) => prev.map((l) => ({ ...l, tax_code: proposedFor(l, data) })))   // v1.21.8: no para mercancía
    })
    return () => { alive = false }
  }, [header.partner_id, company.id, purchase])
  // v0.96.0 · los suplidos pendientes (sin la 0135 en Supabase, el formulario funciona igual, solo que sin ellos)
  useEffect(() => {
    if (purchase) return
    supabase.rpc('outlays_list', { p_company: company.id }).then(({ data }) => setOutlays((data?.rows ?? []).filter((r) => Number(r.pending) > 0)))
  }, [company.id, purchase, message])
  // v0.98.0 · las partes vinculadas (sin la 0137 en Supabase, el formulario funciona igual, solo que sin la casilla)
  const [canRelate, setCanRelate] = useState(false)
  useEffect(() => {
    supabase.from('related_parties').select('partner_id, relation').eq('company_id', company.id)
      .then(({ data, error: e }) => { setCanRelate(!e); setRelatedParties(data ?? []) })
  }, [company.id, message])
  const outlayPending = purchase ? 0 : outlays.filter((r) => r.partner_id === header.partner_id).reduce((s, r) => s + cents(r.pending), 0) / 100
  // Descontar un anticipo: una línea a su cuenta, con su impuesto y lo que queda pendiente (se puede bajar)
  // v1.21.12 · en la divisa del anticipo: 2.000 USD son 2.000, no sus 1.869,16 € (ADR 0143)
  const deductAdvance = (a) => {
    const currency = a.currency_code ?? 'EUR'
    if (currency !== header.currency_code) setHeader((h) => ({ ...h, currency_code: currency, fx_rate: '' }))
    const line = { account_no: a.account_no ?? '', amount: String(advanceAmount(a)).replace('.', language === 'en' ? '.' : ','), tax_code: a.tax_code ?? '', description: '', advance_invoice_id: a.invoice_id }
    setLines((prev) => [...prev.filter((l) => l.account_no.trim() || l.amount), line])
    setPreview(null)
  }
  const partnerAdvances = header.partner_id ? advances.filter((a) => !a.partner_id || a.partner_id === header.partner_id) : []
  const advanceOf = (id) => advances.find((a) => a.invoice_id === id) ?? creditState?.advances.find((a) => a.invoice_id === id)
  const set = (field) => (e) => {
    setHeader({ ...header, [field]: e.target.value }); setPreview(null)
    if (field === 'corrected_invoice_id' || field === 'document_kind') setLines((prev) => prev.map((l) => ({ ...l, credited: '', material_key: '', quantity: '', credit_mode: '' })))   // el bien y el material eran de la otra factura
  }
  // Al elegir el tercero de una factura recibida, su retención por defecto (la ficha manda, como en los ERP)
  const choosePartner = (e) => {
    const p = partners.find((x) => x.id === e.target.value)
    setOutlay('')
    const rel = relatedParties.find((x) => x.partner_id === e.target.value)
    setHeader({ ...header, partner_id: e.target.value, related_party: Boolean(rel), relation: rel?.relation ?? 'shareholder_company', fair_value: '',
                withholding_code: purchase ? p?.withholding_code ?? '' : header.withholding_code })
    // al cambiar de proveedor, lo propuesto para el anterior se quita
    if (proposal) setLines((prev) => prev.map((l) => (l.tax_code === proposal ? { ...l, tax_code: '' } : l)))
    setProposal('')
    setPreview(null)
  }
  const setLine = (i, field, value) => {
    setLines((prev) => prev.map((l, j) => {
      if (j !== i) return l
      const next = { ...l, [field]: value, ...(field === 'account_no' ? { credited: '', material_key: '' } : {}) }
      return field === 'account_no' ? { ...next, tax_code: proposedFor(next, proposal) } : next
    }))
    setPreview(null); setError('')
  }
  // v0.62.0 (ADR 0069): una factura de anticipo va a la 438 (de clientes) o la 407 (a proveedores), no a ventas o compras
  // v0.62.2 (AF-51): el anticipo de una compra de inmovilizado, a la 239 (material) o la 209 (intangible)
  const advancePrefix = purchase ? '407' : '438'
  const advanceRe = purchase ? /^(407|239|209)/ : /^438/
  // v1.21.5 · la rectificativa de un anticipo también va a su cuenta
  const correctsAdvance = header.document_kind === 'credit_memo' && Boolean(invoices.find((i) => i.id === header.corrected_invoice_id)?.is_advance)
  const accounts = allAccounts.filter((a) => (header.is_advance || correctsAdvance ? advanceRe.test(a.account_no) : a.normal))
  const byNo = (no) => allAccounts.find((a) => a.account_no === no.trim())
  const rate = (code) => Number(taxes.find((x) => x.tax_code === code)?.rate_pct ?? 0)
  const credit = header.document_kind === 'credit_memo'
  // v1.21.3 · una emitida se contabiliza en la fecha de la operación. Las recibidas y las rectificativas siguen con la de registro
  const withOperation = !purchase && !credit
  const operationDate = header.operation_date || header.invoice_date
  // v1.21.6 · rectificativa recibida: si manda la recepción, se registra el día en que llegó
  const receivedCredit = purchase && credit
  const creditReceived = header.received_on || header.invoice_date
  const registrationDate = header.posting_date || (receivedCredit && byReception(header.correction_cause) ? creditReceived : header.invoice_date)
  const beforeInvoice = withOperation && operationDate < header.invoice_date
  const [dateNotices, setDateNotices] = useState(null)
  useEffect(() => {
    if (!beforeInvoice) return undefined
    let alive = true
    supabase.rpc('invoice_date_notices', { p_company: company.id, p_invoice_date: header.invoice_date, p_operation_date: operationDate })
      .then(({ data }) => { if (alive) setDateNotices(data ?? null) })
    return () => { alive = false }
  }, [beforeInvoice, company.id, header.invoice_date, operationDate])
  // v1.21.4 · anticipos que se descuentan y no constan cobrados (o pagados): se avisa, no se bloquea (ADR 0135)
  const deducted = lines.map((l) => l.advance_invoice_id).filter(Boolean).join()
  const [uncollected, setUncollected] = useState([])
  useEffect(() => {
    if (!deducted) return undefined
    let alive = true
    supabase.rpc('uncollected_advances', { p_company: company.id, p_invoices: deducted.split(',') }).then(({ data }) => { if (alive) setUncollected(data ?? []) })
    return () => { alive = false }
  }, [company.id, deducted])
  // v1.21.5 · rectificativa: cuánto le queda a la factura y qué anticipos descontó, que puede devolver (ADR 0136)
  const corrected = credit ? header.corrected_invoice_id : ''
  const [creditState, setCreditState] = useState(null)
  useEffect(() => {
    if (!corrected) return undefined
    let alive = true
    supabase.rpc('invoice_credit_state', { p_invoice: corrected }).then(({ data }) => {
      if (!alive) return
      setCreditState(data ? { ...data, id: corrected } : null)
      // v1.21.12 · el abono va en la divisa y al tipo de su factura
      if (data?.currency_code) setHeader((h) => ({ ...h, currency_code: data.currency_code, fx_rate: data.currency_code === 'EUR' ? '' : String(Number(data.fx_rate)).replace('.', language === 'en' ? '.' : ',') }))
    })
    return () => { alive = false }
  }, [corrected, message])   // eslint-disable-line react-hooks/exhaustive-deps -- el idioma solo cambia la coma del tipo
  const creditNow = corrected && creditState?.id === corrected ? creditState : null
  // v1.21.10 · los bienes de esa factura: si hay varios en la cuenta, se pregunta cuál corrige la línea (ADR 0141)
  const [assetOptions, setAssetOptions] = useState({ id: '', rows: [] })
  useEffect(() => {
    if (!corrected) return undefined
    let alive = true
    supabase.rpc('credit_asset_options', { p_invoice: corrected }).then(({ data }) => { if (alive) setAssetOptions({ id: corrected, rows: data ?? [] }) })
    return () => { alive = false }
  }, [corrected, message])
  const assetChoices = (l) => (corrected && assetOptions.id === corrected ? creditChoices(assetOptions.rows, l.account_no) : [])
  // v1.21.11 · el almacén: qué material trae la línea y cuánto; en un abono, si vuelve al proveedor o es una rebaja (ADR 0142)
  const [stock, setStock] = useState(null)
  const [materials, setMaterials] = useState([])
  useEffect(() => {
    if (!purchase) return undefined
    let alive = true
    supabase.rpc('stock_overview', { p_company: company.id }).then(({ data }) => { if (alive) setStock(data?.settings ? { start: data.settings.start_date } : null) })
    supabase.from('materials').select('id, code, name, name_en, unit, purchase_account').eq('company_id', company.id).order('sort').order('code')
      .then(({ data }) => { if (alive) setMaterials(data ?? []) })
    return () => { alive = false }
  }, [company.id, purchase, message])
  const [creditMaterials, setCreditMaterials] = useState({ id: '', rows: [] })
  useEffect(() => {
    if (!corrected || !purchase) return undefined
    let alive = true
    supabase.from('invoice_lines').select('line_no, material_id, quantity, amount').eq('invoice_id', corrected).not('material_id', 'is', null).order('line_no')
      .then(({ data }) => { if (alive) setCreditMaterials({ id: corrected, rows: data ?? [] }) })
    return () => { alive = false }
  }, [corrected, purchase, message])
  const inStock = purchase && !header.is_advance && Boolean(stock) && registrationDate >= stock.start
  const creditRows = corrected ? (creditMaterials.id === corrected ? creditMaterials.rows : []) : null
  const materialOf = (l) => (inStock && !l.advance_invoice_id ? materialChoices({ accountNo: l.account_no, materials, credit, lines: creditRows }) : [])
  // v1.21.5 · compras apuntadas sin factura (4009) a la fecha de registro: con la factura, el gasto saldría dos veces
  const receivedOn = purchase && !credit && !header.is_advance ? registrationDate : ''
  const [unreceived, setUnreceived] = useState(null)
  useEffect(() => {
    if (!receivedOn) return undefined
    let alive = true
    supabase.rpc('unreceived_purchases', { p_company: company.id, p_date: receivedOn }).then(({ data }) => { if (alive) setUnreceived(data ?? null) })
    return () => { alive = false }
  }, [receivedOn, company.id])
  const reduces = (l) => (credit && !l.advance_invoice_id) || (!credit && Boolean(l.advance_invoice_id)) || (!l.advance_invoice_id && REDUCING.includes(byNo(l.account_no)?.template_account))

  // v0.91.0 · en divisa, los importes se escriben en la divisa y el ERP los pasa a euros (importe / tipo)
  const foreign = header.currency_code !== 'EUR'
  const fxRate = foreign ? parseRate(header.fx_rate) : 1
  const eurOf = (c) => (fxRate ? Math.round(c / fxRate) : 0)   // céntimos de divisa → céntimos de euro (orientativo)

  // Totales orientativos en pantalla (el cálculo oficial lo hace la base de datos). En divisa, en euros: el impuesto va
  // sobre la base en euros
  const usedLines = lines.filter((l) => l.account_no.trim() && cents(l.amount) > 0)
  const byTax = {}, selfBase = {}
  // v1.21.8 · qué es el anticipo (bienes o servicios) y qué líneas se declaran con la entrega
  const categoryOf = (code) => taxes.find((x) => x.tax_code === code)?.rate_category
  const euAdvance = header.is_advance && !credit && usedLines.some((l) => isEu(categoryOf(l.tax_code)))
  const advanceFor = header.advance_for || (usedLines.some((l) => l.account_no.startsWith('209')) ? 'services' : 'goods')
  const waits = (l) => isEu(categoryOf(l.tax_code)) && (l.advance_invoice_id ? waiting.includes(l.advance_invoice_id) : correctsAdvance ? waiting.includes(header.corrected_invoice_id) : euAdvance && advanceFor === 'goods')
  for (const l of usedLines) {
    const c = (reduces(l) ? -1 : 1) * (foreign ? eurOf(cents(l.amount)) : cents(l.amount))
    byTax[l.tax_code] = (byTax[l.tax_code] ?? 0) + c
    if (!waits(l)) selfBase[l.tax_code] = (selfBase[l.tax_code] ?? 0) + c
  }
  const baseFc = usedLines.reduce((s, l) => s + (reduces(l) ? -1 : 1) * cents(l.amount), 0)
  const base = Object.values(byTax).reduce((s, v) => s + v, 0)
  // En ISP / adquisición intracomunitaria la cuota la declara la empresa (no la cobra el proveedor): no suma al total
  const selfAssessedCode = (code) => ['reverse_charge', 'intra_eu_acquisition'].includes(taxes.find((x) => x.tax_code === code)?.rate_category)
  const tax = Object.entries(byTax).filter(([code]) => !selfAssessedCode(code))
    .reduce((s, [code, b]) => s + Math.round((b * rate(code)) / 100), 0)
  const selfAssessed = Object.entries(selfBase).filter(([code]) => selfAssessedCode(code))
    .reduce((s, [code, b]) => s + Math.round((b * rate(code)) / 100), 0)
  // Retención IRPF sobre la base (sin el impuesto): se resta de lo que se paga o se cobra
  const whRate = Number(withholdings.find((w) => w.withholding_code === header.withholding_code)?.rate_pct ?? 0)
  const withheld = Math.round((base * whRate) / 100)
  // v0.95.0 · retención de garantía sobre la base: no se paga (o no se cobra) hasta que acaba la garantía
  const retentionPct = parseFloat(String(header.retention_pct).replace(',', '.')) || 0
  const retained = Math.round((base * retentionPct) / 100)
  const partner = partners.find((p) => p.id === header.partner_id)
  // Recargo de equivalencia: venta a un cliente en recargo, o compra de una empresa en recargo
  const companyRE = company.vat_regime === 'equivalence_surcharge'
  const addsSurcharge = (!purchase && partner?.equivalence_surcharge) || (purchase && companyRE)
  const surcharge = addsSurcharge ? Object.entries(byTax).reduce((s, [code, b]) =>
    s + Math.round((b * Number(taxes.find((x) => x.tax_code === code)?.equivalence_surcharge_pct ?? 0)) / 100), 0) : 0
  const total = base + tax + surcharge
  // v0.96.0 · suplidos: se cobran con la factura, pero no son base ni llevan impuesto ni retención
  const withOutlay = !purchase && header.document_kind === 'invoice' && !header.is_advance && !foreign && outlayPending > 0
  const outlayCents = withOutlay ? cents(outlay) : 0
  // v0.98.0 · con una parte vinculada, a valor razonable: la diferencia con el precio va a reservas
  const withRelated = canRelate && !foreign && !(header.is_advance && !credit)
  const related = withRelated && header.related_party
  const split = related && amountOf(header.fair_value) > 0 && base !== 0 ? relatedSplit(invoiceType, Math.abs(base) / 100, amountOf(header.fair_value)) : null
  const foreignPartner = partner && partner.tax_territory !== company.tax_territory
  const taxOf = (code) => taxes.find((x) => x.tax_code === code)
  // v1.21.8 · operaciones con otro país de la UE: NIF-IVA, prueba del transporte, anticipo y fecha en que se declara (ADR 0139)
  const euLines = usedLines.map((l) => ({ account: l.account_no, category: categoryOf(l.tax_code), advanceFor: l.advance_invoice_id ? (waiting.includes(l.advance_invoice_id) ? 'goods' : 'services') : advanceFor }))
  const euAlerts = partner ? euNotices({ type: invoiceType, credit, advance: header.is_advance, vat: partner.vat_registration_no, lines: euLines }) : []
  const euGoods = !purchase && !header.is_advance && euLines.length > 0 && euLines.every((l) => l.category === 'intra_eu' && euNature('sale', l.account, l.advanceFor) !== 'services')
  const descr = (x) => (language === 'en' ? x.description_en || x.description : x.description)

  function payload() {
    return {
      company_id: company.id,
      invoice_type: invoiceType,
      ...header,
      is_advance: header.document_kind === 'invoice' && header.is_advance,
      advance_for: euAdvance ? advanceFor : null,
      withholding_code: header.withholding_code || null,
      retention_pct: retentionPct || null,
      retention_due_date: retentionPct ? header.retention_due_date || null : null,
      contract_id: (purchase && header.contract_id) || null,
      posting_date: withOperation ? operationDate : registrationDate,
      correction_cause: (receivedCredit && header.correction_cause) || null,
      received_on: receivedCredit ? creditReceived : null,
      operation_date: withOperation ? operationDate : null,
      lines: [...usedLines.map(({ credited, material_key, quantity, credit_mode, ...l }) => ({ ...l, ...creditTarget(assetChoices(l), credited),
        ...materialTarget(materialOf(l), { material_key, quantity, credit_mode }, credit), amount: cents(l.amount) / 100 })), ...(outlayCents > 0 ? [{ outlay: true, amount: outlayCents / 100, description: 'Suplidos' }] : [])],
      currency_code: header.currency_code,
      fx_rate: foreign ? fxRate : 1,
      related_party: related, relation: related ? header.relation : null, fair_value: related ? amountOf(header.fair_value) || null : null,
    }
  }

  async function showPreview() {
    setError(''); setMessage('')
    const miss = usedLines.map((l) => materialMissing(materialOf(l), l, credit, credit)).find(Boolean)
    if (miss) return setError(t(`stock.inv.miss.${miss}`))
    const { data, error } = await supabase.rpc('preview_invoice', { p: payload() })
    if (error) return setError(error.message)
    setPreview(data)
  }

  async function post() {
    setError(''); setMessage(''); setBusy(true)
    const { data, error } = await supabase.rpc('post_invoice', { p: payload() }).single()
    setBusy(false)
    if (error) return setError(error.message)
    const done = t('invoicePosted').replace('{no}', data.invoice_no).replace('{entry}', data.entry_no)
    setMessage(done)
    notice.success({ title: done, lines: outlayCents > 0 ? [t('srv.inv.line').replace('{a}', money(outlayCents / 100, language)).replace('{b}', money((total - withheld - retained + outlayCents) / 100, language))] : [] })
    setHeader(emptyHeader()); setLines([emptyLine()]); setProposal(''); setOutlay(''); setPreview(null)
    onPosted?.()
  }

  const otherCurrency = (a) => (a.currency_code ?? 'EUR') !== header.currency_code
  const advanceText = (a, key, fxKey) => t((a.currency_code ?? 'EUR') === 'EUR' ? key : fxKey).replace('{n}', a.external_document_no || a.invoice_no)
    .replace('{x}', (a.currency_code ?? 'EUR') === 'EUR' ? money(a.pending, language) : fcText(advanceAmount(a), a.currency_code, language))
  const partnerInvoices = invoices.filter((i) => i.partner_id === header.partner_id && i.document_kind === 'invoice')
  const listId = `cuentas-factura-${invoiceType}`
  const previewRows = preview?.filter((r) => r.line_role !== 'tax_exempt') ?? []

  return (
    <section className="tarjeta factura">
      <h2>{purchase ? t('newPurchaseInvoice') : t('newSalesInvoice')}</h2>

      <div className="rejilla-cabecera">
        <label>{t('documentKind')}
          <select value={header.document_kind} onChange={set('document_kind')}>
            <option value="invoice">{t('kind.invoice')}</option>
            <option value="credit_memo">{t('kind.credit_memo')}</option>
          </select>
        </label>
        <label>{purchase ? t('vendorOrCreditor') : t('customerOrDebtor')}
          <select value={header.partner_id} onChange={choosePartner}>
            <option value="">—</option>
            {partners.map((p) => (
              <option key={p.id} value={p.id}>{p.account_no} · {p.name}</option>
            ))}
          </select>
        </label>
      </div>
      {partners.length === 0 && (
        <p className="aviso">{t('noPartnersForInvoice')} <Link to={companyPath(company.id, 'partners')} className="enlace">{t('actionAddPartner')} →</Link></p>
      )}
      {header.document_kind === 'invoice' && (
        <label className="casilla">
          <input type="checkbox" checked={header.is_advance}
                 onChange={(e) => { setHeader({ ...header, is_advance: e.target.checked }); setLines([emptyLine()]); setPreview(null) }} />
          {' '}{t('adv.isAdvance')}
        </label>
      )}
      {header.is_advance && header.document_kind === 'invoice' && (
        <p className="ayuda">💶 {t(purchase ? 'adv.helpPurchase' : 'adv.helpSale')}
          {accounts.length === 0 && <> <Link to={companyPath(company.id, 'accounts')} className="enlace">{t('adv.createAccount').replace('{a}', advancePrefix)} →</Link></>}
        </p>
      )}
      {!header.is_advance && header.document_kind === 'invoice' && partnerAdvances.length > 0 && (
        <div className="aviso anticipos">
          {t('adv.pending')}
          {partnerAdvances.map((a) => (
            <button key={a.invoice_id} type="button" className="enlace" disabled={lines.some((l) => l.advance_invoice_id === a.invoice_id) || (otherCurrency(a) && usedLines.length > 0)}
                    onClick={() => deductAdvance(a)}>
              {' '}{otherCurrency(a) && usedLines.length > 0 ? t('fx.advOther').replace('{n}', a.external_document_no || a.invoice_no).replace('{c}', a.currency_code ?? 'EUR') : advanceText(a, 'adv.deduct', 'fx.advDeduct')}
            </button>
          ))}
        </div>
      )}
      {!purchase && partner?.equivalence_surcharge && <p className="ayuda">➕ {t('reCustomerHint')}</p>}
      {purchase && companyRE && <p className="ayuda">➕ {t('reCompanyHint')}</p>}
      {foreignPartner && <p className="ayuda">🌍 {t('foreignPartnerHint').replace('{t}', t(`territory.${partner.tax_territory}`))}</p>}
      {taxes.length === 0 && (
        <p className="aviso">{t('noTaxesForInvoice')} <Link to={companyPath(company.id, 'taxes')} className="enlace">{t('actionSetupTaxes')} →</Link></p>
      )}

      {credit && (
        <div className="rejilla-cabecera">
          <label>{t('correctedInvoice')}
            <select value={header.corrected_invoice_id} onChange={set('corrected_invoice_id')}>
              <option value="">—</option>
              {partnerInvoices.map((i) => (
                <option key={i.id} value={i.id}>{i.external_document_no ?? i.invoice_no} · {i.invoice_date}</option>
              ))}
            </select>
          </label>
          <label>{t('correctedReference')}
            <input value={header.corrected_reference} onChange={set('corrected_reference')}
                   disabled={Boolean(header.corrected_invoice_id)} />
          </label>
        </div>
      )}
      {creditNow?.advances.length > 0 && (
        <div className="aviso anticipos">
          {t('rfd.advances')}
          {creditNow.advances.map((a) => (
            <button key={a.invoice_id} type="button" className="enlace" disabled={lines.some((l) => l.advance_invoice_id === a.invoice_id)} onClick={() => deductAdvance({ ...a, currency_code: creditNow.currency_code })}>
              {' '}{advanceText({ ...a, currency_code: creditNow.currency_code }, 'rfd.giveBack', 'fx.advGiveBack')}
            </button>
          ))}
        </div>
      )}

      <div className="rejilla-cabecera">
        {purchase && (
          <label>{t('vendorInvoiceNo')}
            <input value={header.external_document_no} onChange={set('external_document_no')} required />
          </label>
        )}
        <label>{t('invoiceDate')}
          <DateField value={header.invoice_date} company={company} id="factura-fecha" monthHint={!withOperation}
                     onChange={(d) => { setHeader((h) => ({ ...h, invoice_date: d })); setPreview(null) }} />
        </label>
        {withOperation ? (
          <label>{t(header.is_advance ? 'opd.collected' : 'opd.date')}
            <DateField value={operationDate} company={company} id="factura-operacion"
                       onChange={(d) => { setHeader((h) => ({ ...h, operation_date: d })); setPreview(null) }} />
          </label>
        ) : (
          <label>{t('registrationDate')}
            <DateField value={registrationDate} company={company} id="factura-registro"
                       onChange={(d) => { setHeader((h) => ({ ...h, posting_date: d })); setPreview(null) }} />
          </label>
        )}
      </div>
      {receivedCredit && (
        <CreditMemoPeriod company={company} cause={header.correction_cause} receivedOn={creditReceived} postingDate={registrationDate} corrected={header.corrected_invoice_id}
                          onCause={(c) => { setHeader((h) => ({ ...h, correction_cause: c })); setPreview(null) }}
                          onReceived={(d) => { setHeader((h) => ({ ...h, received_on: d })); setPreview(null) }} />
      )}
      {withOperation && <p className="ayuda">{t(euAdvance && advanceFor === 'goods' ? 'eu.advanceDate' : header.is_advance ? 'opd.helpAdvance' : 'opd.help')}</p>}
      {beforeInvoice && <OperationNotices waits={euAdvance && advanceFor === 'goods'} euDate={euGoods ? euSupplyDate(operationDate, header.invoice_date) : null} date={operationDate} advance={header.is_advance} notices={dateNotices} tax={company.tax_territory === 'canary_islands' ? 'IGIC' : 'IVA'} t={t} />}
      {receivedOn && unreceived && (
        <div className="avisos-operacion" role="note"><p>⚠ {t('rfd.unreceived')}</p><UnbilledSales items={unreceived} steps purchase /></div>
      )}
      <div className="rejilla-cabecera divisa-factura">
        <label>{t('fx.currency')}
          <select value={header.currency_code} disabled={Boolean(creditNow?.currency_code)} onChange={(e) => { setHeader({ ...header, currency_code: e.target.value, fx_rate: '' }); setPreview(null) }}>
            {CURRENCIES.map((c) => <option key={c} value={c}>{c}</option>)}
          </select>
        </label>
        {foreign && (
          <label>{t('fx.rate')}
            <input inputMode="decimal" placeholder={t('fx.ratePlaceholder')} value={header.fx_rate} onChange={set('fx_rate')} readOnly={Boolean(creditNow?.currency_code)}
                   aria-describedby="ayuda-tipo" className={header.fx_rate && !fxRate ? 'invalido' : ''} />
          </label>
        )}
      </div>
      {foreign && <p className="ayuda" id="ayuda-tipo">💱 {creditNow?.currency_code ? t('fx.creditRate') : t('fx.rateHelp').replaceAll('{c}', header.currency_code)}</p>}
      {foreign && !credit && lines.some((l) => l.advance_invoice_id) && <p className="ayuda">{t('fx.advTranches')}</p>}
      {foreign && <p className="ayuda">{t('fx.linesInCurrency').replace('{c}', header.currency_code)}</p>}
      <input placeholder={t('invoiceDescription')} value={header.description} onChange={set('description')} />
      {withholdings.length > 0 && (
        <label className="retencion">{t('withholding')}
          <select value={header.withholding_code} onChange={set('withholding_code')}>
            <option value="">{t('noWithholding')}</option>
            {withholdings.map((w) => (
              <option key={w.withholding_code} value={w.withholding_code}>
                IRPF {Number(w.rate_pct).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES')} % · {descr(w)}
              </option>
            ))}
          </select>
          {purchase && partner?.withholding_code && header.withholding_code === partner.withholding_code && (
            <span className="ayuda"> {t('withholdingFromPartner')}</span>
          )}
        </label>
      )}

      {!credit && !header.is_advance && (
        <>
          <div className="rejilla-cabecera">
            <label>{t('ret.inv.pct')}
              <input inputMode="decimal" placeholder="0" value={header.retention_pct} onChange={set('retention_pct')} aria-describedby="ayuda-garantia" />
            </label>
            {retentionPct > 0 && (
              <label>{t('ret.inv.due')}
                <input type="date" value={header.retention_due_date} onChange={set('retention_due_date')} />
              </label>
            )}
            {purchase && contracts.length > 0 && (
              <label>{t('ret.inv.contract')}
                <select value={header.contract_id} onChange={set('contract_id')}>
                  <option value="">{t('ret.inv.noContract')}</option>
                  {contracts.map((c) => <option key={c.id} value={c.id}>{(language === 'en' && c.name_en) || c.name}</option>)}
                </select>
              </label>
            )}
          </div>
          {retentionPct > 0 && <p className="ayuda" id="ayuda-garantia">{t(purchase ? 'ret.inv.helpPurchase' : 'ret.inv.helpSale')}</p>}
        </>
      )}
      {usedLines.some((l) => taxOf(l.tax_code)?.rate_category === 'reverse_charge_sale') && <p className="ayuda">{t('ret.inv.reverse')}</p>}

      <p className="ayuda">{purchase ? t('purchaseLinesHelp') : t('salesLinesHelp')}</p>
      {proposal && <p className="ayuda" role="status">{t('vc.proposal')}</p>}
      <datalist id={listId}>
        {accounts.map((a) => <option key={a.id} value={a.account_no} label={accountName(a, language)} />)}
      </datalist>

      {lines.map((l, i) => {
        const account = byNo(l.account_no)
        const lineTax = taxOf(l.tax_code)
        return (
          <div key={i} className="linea-factura">
            <div className="cuenta-linea">
              <input list={listId} placeholder={t('baseAccount')} aria-label={t('baseAccount')} value={l.account_no} autoComplete="off"
                     disabled={Boolean(l.advance_invoice_id)} inputMode="numeric" className={l.account_no.trim() && !account ? 'invalido' : ''}
                     onChange={(e) => setLine(i, 'account_no', e.target.value)} />
              <span className="nombre-cuenta">
                {account ? accountName(account, language) : l.account_no.trim() ? t('accountNotFound') : ''}
                {account && reduces(l) && <strong className="reduce"> · {t('reduces')}</strong>}
                {l.advance_invoice_id && <em className="linea-anticipo"> · {t(credit ? 'rfd.advanceLine' : 'adv.line').replace('{n}', advanceOf(l.advance_invoice_id)?.external_document_no || advanceOf(l.advance_invoice_id)?.invoice_no || '')}</em>}
              </span>
            </div>
            <input placeholder={t('baseAmount')} aria-label={t('baseAmount')} inputMode="decimal" value={l.amount}
                   onChange={(e) => setLine(i, 'amount', e.target.value)} />
            <select value={l.tax_code} aria-label={t('taxCode')} disabled={Boolean(l.advance_invoice_id)} onChange={(e) => setLine(i, 'tax_code', e.target.value)}>
              <option value="">{t('taxCode')}</option>
              {taxes.map((x) => (
                <option key={x.tax_code} value={x.tax_code}>{taxLabel(x, t, language)}</option>
              ))}
            </select>
            <button type="button" className="secundario" disabled={lines.length === 1} title={t('removeLine')}
                    onClick={() => { setLines(lines.filter((_, j) => j !== i)); setPreview(null) }}>✕</button>
            {assetChoices(l).length > 1 && (
              <label className="bien-linea">{t(purchase ? 'fa.creditWhich' : 'fa.creditWhichSale')}
                <select value={l.credited ?? ''} onChange={(e) => setLine(i, 'credited', e.target.value)}>
                  <option value="">—</option>
                  {assetChoices(l).map((c) => <option key={c.key} value={c.key}>{c.asset_code ? `${c.asset_code} · ${c.asset_name}` : `${t('fa.creditLine').replace('{n}', c.line_no)}${c.description ? ` · ${c.description}` : ''}`} · {money(c.amount, language)}</option>)}
                </select>
              </label>
            )}
            {materialOf(l).length > 0 && (
              <div className="material-linea">
                <label>{t('stock.inv.material')}
                  <select value={l.material_key ?? ''} onChange={(e) => setLine(i, 'material_key', e.target.value)}>
                    <option value="">{t(credit ? 'stock.inv.choose' : 'stock.inv.none')}</option>
                    {materialOf(l).map((c) => <option key={c.key} value={c.key}>{nameOf(c, language)}{c.line_no ? ` · ${qtyText(c.quantity, language)} ${t(`stock.unit.${c.unit}`)} · ${money(c.amount, language)}` : ''}</option>)}
                  </select>
                </label>
                {credit && l.material_key && (
                  <label>{t('stock.inv.mode')}
                    <select value={l.credit_mode ?? ''} onChange={(e) => setLine(i, 'credit_mode', e.target.value)}>
                      <option value="">{t('stock.inv.choose')}</option>
                      <option value="return">{t('stock.inv.return')}</option>
                      <option value="price">{t('stock.inv.price')}</option>
                    </select>
                  </label>)}
                {l.material_key && (!credit || l.credit_mode === 'return') && (
                  <label>{t('stock.qty').replace('{u}', t(`stock.unit.${materialOf(l).find((c) => c.key === l.material_key)?.unit ?? 'unit'}`))}
                    <input inputMode="decimal" value={l.quantity ?? ''} onChange={(e) => setLine(i, 'quantity', e.target.value)} />
                  </label>)}
                <p className="ayuda">{t(credit ? (l.credit_mode === 'price' ? 'stock.inv.helpPrice' : 'stock.inv.helpReturn') : l.material_key ? 'stock.inv.help' : 'stock.inv.warn')}</p>
              </div>
            )}
            {inStock && credit && creditRows?.length > 0 && !materialOf(l).length && /^60[689]/.test(l.account_no.trim()) && !purchaseAccountOf(l.account_no) && (
              <p className="aviso bien-linea">⚠ {t('stock.inv.account')}</p>
            )}
            {lineTax?.exemption_key && <span className="causa-exencion">{descr(lineTax)}</span>}
          </div>
        )
      })}
      <button type="button" className="secundario" onClick={() => setLines([...lines, emptyLine()])}>
        + {t('addLine')}
      </button>
      {euAdvance && (
        <label>{t('eu.advanceFor')}
          <select value={advanceFor} onChange={set('advance_for')}>
            <option value="goods">{t('eu.for.goods')}</option>
            <option value="services">{t('eu.for.services')}</option>
          </select>
        </label>
      )}
      {euAlerts.length > 0 && (
        <ul className="avisos-operacion" role="status">
          {euAlerts.map((k) => <li key={k} className={k === 'block' || k === 'vat' ? 'alerta' : ''}>{t(`eu.${k}`).replace('{n}', partner.vat_registration_no || '—')}</li>)}
        </ul>
      )}
      {!credit && uncollected.filter((a) => deducted.includes(a.invoice_id)).map((a) => (
        <p key={a.invoice_id} className="aviso" role="status">⚠ {t(purchase ? 'adv.unpaid' : 'adv.uncollected').replace('{n}', a.invoice_no).replace('{x}', money(a.pending, language))}</p>
      ))}
      {creditNow && !correctsAdvance && -base > cents(creditNow.left) && (
        <p className="aviso" role="status">⚠ {t('rfd.excess').replace('{x}', money(creditNow.left, language)).replace('{b}', money(-base / 100, language))}</p>
      )}
      {withOutlay && (
        <div className="suplidos-factura">
          <p>{t('srv.inv.pending').replace('{a}', money(outlayPending, language))}</p>
          <label>{t('srv.inv.amount')}
            <input inputMode="decimal" placeholder="0" value={outlay} onChange={(e) => { setOutlay(e.target.value); setPreview(null) }} />
          </label>
          <button type="button" className="secundario" onClick={() => { setOutlay(String(outlayPending)); setPreview(null) }}>{t('srv.inv.addAll')}</button>
        </div>
      )}

      {withRelated && (
        <div className="vinculada-factura">
          <label className="casilla">
            <input type="checkbox" checked={header.related_party} onChange={(e) => { setHeader({ ...header, related_party: e.target.checked }); setPreview(null) }} />
            {' '}{t('rel.isRelated')}
          </label>
          {related && (<>
            <p className="ayuda">{t(purchase ? 'rel.helpPurchase' : 'rel.helpSale')}</p>
            <div className="rejilla-cabecera">
              <label>{t('rel.relation')}
                <select value={header.relation} onChange={set('relation')}>{RELATIONS.map((r) => <option key={r} value={r}>{t(`rel.relationIs.${r}`)}</option>)}</select>
              </label>
              <label>{t('rel.fairValue')}<input inputMode="decimal" value={header.fair_value} onChange={set('fair_value')} /></label>
            </div>
            {split && <p className="vista-asiento" role="status">{t(`rel.${split.effect}.${invoiceType}`).replace('{f}', money(split.fair, language)).replace('{d}', money(split.difference, language))}</p>}
            <p className="ayuda">{t('rel.taxOnPrice').replaceAll('{t}', company.tax_territory === 'canary_islands' ? 'IGIC' : 'IVA')}</p>
          </>)}
        </div>
      )}

      <div className="totales">
        {foreign && <span>{t('fx.totalFc').replace('{c}', header.currency_code)}: <strong>{fcText((baseFc + Math.round((tax + surcharge) * (fxRate ?? 0))) / 100, header.currency_code, language)}</strong></span>}
        {foreign && <span className="ayuda">{t('fx.inEuros').replace('{r}', fxRate ? rateText(fxRate, language) : '—')}:</span>}
        <span>{t('taxBase')}: <strong>{money(base / 100, language)}</strong></span>
        <span>{t('taxAmount')}: <strong>{money(tax / 100, language)}</strong></span>
        {surcharge > 0 && <span>{t('equivalenceSurcharge')}: <strong>{money(surcharge / 100, language)}</strong></span>}
        <span>{t('invoiceTotal')}: <strong>{money(total / 100, language)}</strong></span>
        {whRate > 0 && <span>{t('withholding')}: <strong>− {money(withheld / 100, language)}</strong></span>}
        {retained > 0 && <span>{t('ret.inv.amount')}: <strong>− {money(retained / 100, language)}</strong></span>}
        {outlayCents > 0 && <span>{t('srv.inv.outlays')}: <strong>+ {money(outlayCents / 100, language)}</strong></span>}
        {(whRate > 0 || retained > 0 || outlayCents > 0) && (
          <span>{purchase ? t('amountToPay') : t('amountToCollect')}: <strong>{money((total - withheld - retained + outlayCents) / 100, language)}</strong></span>
        )}
        {selfAssessed !== 0 && <span>{t('selfAssessed')}: <strong>{money(selfAssessed / 100, language)}</strong></span>}
      </div>

      <div className="fila">
        <button type="button" className="secundario" onClick={showPreview}>{t('previewEntry')}</button>
        <button type="button" disabled={busy || !preview} onClick={post}>{t('postInvoice')}</button>
      </div>
      {!preview && <p className="ayuda">{t('previewFirst')}</p>}

      {preview && (
        <table className="vista-previa">
          <thead>
            <tr><th>{t('account')}</th><th className="num">{t('debit')}</th><th className="num">{t('credit')}</th></tr>
          </thead>
          <tbody>
            {previewRows.map((r) => (
              <tr key={r.line_no}>
                <td><span className="codigo">{r.account_no}</span> {r.account_name}
                  {r.line_role !== 'base' && r.line_role !== 'partner' && (
                    <span className="ayuda"> · {t(`previewRole.${r.line_role}`)}{r.tax_base != null && <> · {t('base')} {money(r.tax_base, language)}</>}</span>
                  )}
                </td>
                <td className="num">{Number(r.debit) ? money(r.debit, language) : ''}</td>
                <td className="num">{Number(r.credit) ? money(r.credit, language) : ''}</td>
              </tr>
            ))}
          </tbody>
        </table>
      )}

      <ErrorBox error={error} company={company} />
      {message && (
        <p className="exito">✓ {message}
          <> · <Link to={companyPath(company.id, 'journal')} className="enlace">{t('seeInJournal')} →</Link></>
        </p>
      )}
    </section>
  )
}

// v1.21.3 · qué pasa cuando la operación es anterior a la factura: el trimestre, el plazo, la liquidación y lo que ya está en la 4309
function OperationNotices({ waits, euDate, date, advance, notices, tax, t }) {
  const { late, settled, unbilled } = notices ?? {}
  return (
    <ul className="avisos-operacion" role="status">
      {euDate ? <li>{t('eu.date').replace('{d}', shortDate(date)).replace('{e}', shortDate(euDate))}</li> : waits ? <li>{t('eu.advancePosted').replace('{d}', shortDate(date))}</li> : <li>{t('opd.posted').replace('{d}', shortDate(date)).replace('{t}', tax).replace('{q}', Math.ceil(Number(date.slice(5, 7)) / 3)).replace('{y}', date.slice(0, 4))}</li>}
      {late && <li className="alerta">{t('opd.late').replace('{d}', shortDate(late.deadline))}</li>}
      {settled && <li className="alerta">{t('opd.settled').replace('{q}', settled.quarter).replace('{y}', settled.year).replace('{t}', settled.tax_type)}</li>}
      {!advance && unbilled && <li className="alerta">{t('opd.unbilled')}<UnbilledSales items={unbilled} steps /></li>}
    </ul>
  )
}
