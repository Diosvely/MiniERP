// =====================================================================
// LAS HERRAMIENTAS DEL CHAT (v1.14.0, ADR 0126)
// ---------------------------------------------------------------------
// Lo que el modelo puede pedir, y nada más. Las de datos las resuelve erp.chat_tool en la base, con la sesión del usuario; la última,
// abrir_pantalla, se resuelve aquí contra una lista cerrada. Todas son de lectura: ninguna crea ni cambia nada.
// Las descripciones son cortas a propósito: viajan en cada vuelta y cuentan en la cuota gratuita.
// =====================================================================

import { SCREEN_NAMES } from './chatScreens.js'

const date = (description) => ({ type: 'string', description: `${description}, AAAA-MM-DD` })
const year = { type: 'integer', description: 'Otro ejercicio, si lo piden (p. ej. «el año pasado»)' }
const tool = (name, description, properties = {}, required = []) =>
  ({ name, description, parameters: { type: 'object', properties, required, additionalProperties: false } })

export const TOOLS = [
  tool('explicar_cuenta', 'Qué es una cuenta del plan contable: para qué sirve, cuándo se carga y se abona, dónde va en las cuentas anuales. Sin importes.',
    { cuenta: { type: 'string', description: '3 o 4 cifras' } }, ['cuenta']),
  tool('saldo_cuenta', 'Saldo de una cuenta o de un grupo de cuentas (572 bancos, 43 clientes, 40 proveedores…), con su desglose.',
    { cuenta: { type: 'string', description: 'Las primeras cifras de la cuenta: 1 a 10' }, fecha: date('Saldo a este día'), ejercicio: year }, ['cuenta']),
  tool('mayor_cuenta', 'Movimientos de una cuenta, del más nuevo al más antiguo, con saldo inicial y final.',
    { cuenta: { type: 'string', description: 'Las primeras cifras de la cuenta' }, desde: date('Desde'), hasta: date('Hasta'), limite: { type: 'integer', description: '1 a 30' }, ejercicio: year }, ['cuenta']),
  tool('estado_financiero', 'Balance de situación (activo, patrimonio, deudas, tesorería) o cuenta de resultados (ventas, gastos, beneficio), con el año anterior.',
    { tipo: { type: 'string', enum: ['balance', 'pyg'] }, fecha: date('Hasta este día'), ejercicio: year }, ['tipo']),
  tool('ratios', 'Los ratios con su fórmula, sus cifras y su zona: liquidez, endeudamiento, rentabilidad, plazos de cobro y pago, EBITDA.', { ejercicio: year }),
  tool('flash_del_dia', 'Cómo va el mes frente al plan: avance, lo que hace falta al día para llegar y las causas de la diferencia.', { fecha: date('El día') }),
  tool('real_contra_presupuesto', 'Hotel, por departamentos: real contra presupuesto, indicadores (ocupación, ADR, GOPPAR…), cuentas que se desvían y si la comida es por cantidad o por precio.',
    { mes: { type: 'string', description: 'AAAA-MM' }, periodo: { type: 'string', enum: ['mes', 'acumulado'], description: 'Solo ese mes (por defecto) o de enero a ese mes' }, ejercicio: year }),
  tool('impuestos', 'Todo lo de impuestos: cuánto se debe a Hacienda por impuesto y trimestre, hasta qué día, qué está pagado, liquidaciones de IGIC o IVA, retenciones e impuesto sobre beneficios.',
    { fecha: date('Cómo estaba ese día'), ejercicio: year }),
  tool('buscar_asientos', 'Busca asientos por una palabra de su concepto o de su documento, con su importe. Para el último pago de algo («pago de la nómina», «alquiler»), esta.',
    { texto: { type: 'string', description: 'Unas palabras del concepto, de 2 a 60 letras' }, desde: date('Desde'), hasta: date('Hasta'), limite: { type: 'integer', description: '1 a 20' }, ejercicio: year }, ['texto']),
  tool('abrir_pantalla', 'Pone un botón para ir a una pantalla del ERP. Úsala si el usuario quiere ver algo.', { pantalla: { type: 'string', enum: SCREEN_NAMES } }, ['pantalla']),
]
const BY_NAME = new Map(TOOLS.map((t) => [t.name, t]))
export const findTool = (name) => BY_NAME.get(name) ?? null

// Lo que se ve mientras se consulta
const LABELS = {
  es: {
    explicar_cuenta: (a) => `Leyendo la ficha de la cuenta ${a}`, saldo_cuenta: (a) => `Consultando el saldo de la ${a}`, mayor_cuenta: (a) => `Mirando los movimientos de la ${a}`,
    estado_financiero: (a, args) => (args.tipo === 'pyg' ? 'Consultando la cuenta de resultados' : 'Consultando el balance'), ratios: () => 'Consultando los ratios',
    flash_del_dia: () => 'Mirando cómo va el mes', real_contra_presupuesto: () => 'Comparando los departamentos con el presupuesto', impuestos: () => 'Leyendo los impuestos que ha calculado el ERP', buscar_asientos: () => 'Buscando asientos', abrir_pantalla: () => 'Preparando la pantalla',
  },
  en: {
    explicar_cuenta: (a) => `Reading the card of account ${a}`, saldo_cuenta: (a) => `Checking the balance of ${a}`, mayor_cuenta: (a) => `Looking at the entries in ${a}`,
    estado_financiero: (a, args) => (args.tipo === 'pyg' ? 'Checking the income statement' : 'Checking the balance sheet'), ratios: () => 'Checking the ratios',
    flash_del_dia: () => 'Looking at how the month is going', real_contra_presupuesto: () => 'Comparing departments with the budget', impuestos: () => 'Reading the taxes the ERP has calculated', buscar_asientos: () => 'Searching journal entries', abrir_pantalla: () => 'Preparing the screen',
  },
}
export const toolLabel = (name, args, language) => LABELS[language === 'en' ? 'en' : 'es'][name](String(args.cuenta ?? '').replace(/\D/g, '').slice(0, 10), args)

// Los datos que manda el modelo: solo los que la herramienta conoce, y como texto o número corto. Si no es un objeto JSON, null
export function readArgs(name, raw) {
  let given = raw
  if (typeof raw === 'string') { try { given = raw.trim() ? JSON.parse(raw) : {} } catch { return null } }
  if (given == null) given = {}
  if (typeof given !== 'object' || Array.isArray(given)) return null
  const known = findTool(name)?.parameters.properties ?? {}
  return Object.fromEntries(Object.entries(given)
    .filter(([k, v]) => Object.hasOwn(known, k) && (typeof v === 'string' || typeof v === 'number') && v !== '')
    .map(([k, v]) => [k, typeof v === 'string' ? v.trim().slice(0, 100) : v]))
}

// El ejercicio de la consulta: el que pide, el de su fecha o el de la pantalla
export function pickYear(args, years, current) {
  if (args.ejercicio !== undefined) return Number.isInteger(Number(args.ejercicio)) ? Number(args.ejercicio) : current
  const day = args.fecha ?? args.hasta ?? args.desde ?? (/^\d{4}-\d{2}$/.test(args.mes ?? '') ? `${args.mes}-28` : undefined)   // el 28: un ejercicio puede no empezar en día 1
  return years.find((y) => typeof day === 'string' && day >= y.desde && day <= y.hasta)?.ejercicio ?? current
}
