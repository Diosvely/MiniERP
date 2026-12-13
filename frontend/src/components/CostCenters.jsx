import { Factory } from 'lucide-react'
import { useI18n } from '../i18n'
import { money } from '../format'
import { nameOf, quantity } from '../costs'
import { useCostMonth } from '../useCostMonth'
import Empty from './Empty'
import ErrorBox from './ErrorBox'
import Loading from './Loading'
import CostBehaviour from './CostBehaviour'

// v0.72.0 · COSTES · CENTROS Y PRODUCTOS (ADR 0083): los centros en el orden del flujo, con la unidad que sale de cada
// uno y la base con que reparte su conversión, y los productos (frascos por caja, kg por frasco, precio de venta).
// v0.75.0 (ADR 0086): y la clasificación fijo / variable de cada cuenta de gasto, editable (CostBehaviour).
export default function CostCenters({ company, readOnly }) {
  const { t, language } = useI18n()
  const { data, error } = useCostMonth(company)
  if (error) return <section className="tarjeta"><h2>{t('cost.centersTitle')}</h2>{error === 'dbMissing' ? <p>{t('cost.dbMissing')}</p> : <ErrorBox error={error} company={company} />}</section>
  if (!data) return <Loading />
  if (!data.centers.length) return <CostEmpty title={t('cost.centersTitle')} />

  const flow = data.centers.filter((c) => ['production', 'finished'].includes(c.kind))
  // La base de reparto en palabras: lo que entra (la unidad del centro anterior) o lo que sale
  const baseText = (c) => {
    if (c.kind === 'scrap') return t('cost.base.scrap')
    if (c.kind === 'outside') return t('cost.base.outside')
    const i = flow.findIndex((x) => x.id === c.id)
    const unit = c.base === 'in' ? (flow[i - 1]?.out_unit ?? c.out_unit) : c.out_unit
    return t(`cost.base.${c.base}`).replace('{u}', t(`cost.unitPl.${unit}`))
  }

  return (
    <>
      <section className="tarjeta">
        <h2>{t('cost.centersTitle')}</h2>
        <p className="ayuda">{t('cost.centersIntro')}</p>
        <div className="tabla-ancha">
          <table className="tabla-costes">
            <thead><tr><th>{t('cost.col.code')}</th><th>{t('cost.col.center')}</th><th>{t('cost.col.does')}</th>
              <th>{t('cost.col.outUnit')}</th><th>{t('cost.col.base')}</th></tr></thead>
            <tbody>
              {data.centers.map((c) => (
                <tr key={c.id} className={`centro-${c.kind}`}>
                  <td className="codigo">{c.code}</td>
                  <td><strong>{nameOf(c, language)}</strong>{c.kind !== 'production' && <> <span className={`insignia tipo-${c.kind}`}>{t(`cost.kind.${c.kind}`)}</span></>}</td>
                  <td>{(language === 'en' ? c.description_en || c.description : c.description) ?? ''}</td>
                  <td>{c.out_unit ? t(`cost.unitPl.${c.out_unit}`) : '—'}</td>
                  <td>{baseText(c)}</td>
                </tr>))}
            </tbody>
          </table>
        </div>
        <p className="ayuda">{t('cost.flowHelp')}</p>
      </section>

      <section className="tarjeta">
        <h2>{t('cost.productsTitle')}</h2>
        <div className="tabla-ancha">
          <table className="tabla-costes">
            <thead><tr><th>{t('cost.col.code')}</th><th>{t('cost.col.product')}</th><th className="num">{t('cost.col.jarsPerBox')}</th>
              <th className="num">{t('cost.col.kgPerJar')}</th><th className="num">{t('cost.col.kgPerBox')}</th><th className="num">{t('cost.col.salePrice')}</th></tr></thead>
            <tbody>
              {data.products.map((p) => (
                <tr key={p.id}>
                  <td className="codigo">{p.code}</td>
                  <td><strong>{nameOf(p, language)}</strong></td>
                  <td className="num">{p.jars_per_box}</td>
                  <td className="num">{quantity(p.kg_per_jar, language)}</td>
                  <td className="num">{quantity(p.jars_per_box * p.kg_per_jar, language)}</td>
                  <td className="num">{p.sale_price == null ? '—' : `${money(p.sale_price, language)} €`}</td>
                </tr>))}
            </tbody>
          </table>
        </div>
        <p className="ayuda">{t('cost.productsHelp')}</p>
      </section>

      <CostBehaviour company={company} readOnly={readOnly} />
    </>
  )
}

// Empresa sin costes: cómo se empieza (el caso Salsas Laurisilva, desde Inicio)
export function CostEmpty({ title }) {
  const { t } = useI18n()
  return (
    <section className="tarjeta">
      <h2>{title}</h2>
      <Empty icon={Factory} text={t('cost.empty')} help={t('cost.emptyHelp')} action={t('cost.emptyAction')} to="/" />
    </section>
  )
}
