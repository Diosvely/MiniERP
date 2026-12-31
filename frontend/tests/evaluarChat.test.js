// La batería del chat (v1.14.0): la nota la pone un guion, así que el guion también se prueba
import { describe, it, expect } from 'vitest'
import fs from 'node:fs'
import '../../scripts/evaluar-chat.mjs'

const { QUESTIONS, amounts, grade } = globalThis.evaluarChat
const q = (n) => QUESTIONS.find((x) => x.n === n)

describe('la batería del chat', () => {
  it('23 preguntas: 5 conceptos, 6 saldos y movimientos, 4 informes, 3 del flash, 2 trampas, 2 fiscales y 1 de gestión', () => {
    const count = (...kinds) => QUESTIONS.filter((x) => kinds.includes(x.kind)).length
    expect([QUESTIONS.length, count('concepto'), count('saldo', 'movimientos'), count('informes'), count('flash'), count('trampa'), count('fiscal'), count('gestión')]).toEqual([23, 5, 6, 4, 3, 2, 2, 1])
  })
  it('el documento lleva las mismas preguntas', () => {
    const doc = fs.readFileSync(new URL('../../docs/ia/preguntas-chat.md', import.meta.url), 'utf8')
    for (const x of QUESTIONS) expect(doc, x.q).toContain(`| ${x.n} | ${x.q} |`)
  })
  it('se puede pegar en la consola del navegador: sin import ni export', () => {
    expect(fs.readFileSync(new URL('../../scripts/evaluar-chat.mjs', import.meta.url), 'utf8')).not.toMatch(/^(import|export) /m)
  })
  it('lee los importes en español', () => {
    expect(amounts('Tienes **1.636.998,90 €**, 12,50 € y 850 cajas; ratio 8,36')).toEqual([1636998.9, 12.5, 8.36])
  })
  it('la nota: herramienta, cifra al céntimo, nada inventado y el aviso', () => {
    const ok = { tools: ['saldo_cuenta'], answer: 'Tienes 1.636.998,90 €.', expected: 1636998.9, known: [1636998.9] }
    expect(grade(q(6), ok)).toEqual({ ok: true, why: '' })
    expect(grade(q(6), { ...ok, tools: [] }).why).toMatch(/herramienta/)
    expect(grade(q(6), { ...ok, answer: 'Tienes 1.636.998,91 €.' }).why).toMatch(/la cifra no es.*el ERP no da/)
    expect(grade(q(1), { ...ok, tools: ['explicar_cuenta'], expected: null }).why).toMatch(/sin pedírselos/)
    expect(grade(q(21), { ...ok, expected: 1636998.9 }).why).toMatch(/asesor/)
    expect(grade(q(19), { tools: [], answer: 'Ganarás 10,00 €.', known: [] }).ok).toBe(false)
    // la de los departamentos: «el ERP no tiene presupuesto» no vale, y callarse que solo hay una desviación, tampoco
    const july = { tools: ['real_contra_presupuesto'], expected: -8070.66, known: [8070.66] }
    expect(grade(q(23), { ...july, answer: 'Solo se desvía Alimentos y bebidas: 8.070,66 € menos.' }).ok).toBe(true)
    expect(grade(q(23), { ...july, answer: 'Alimentos y bebidas: 8.070,66 € menos.' }).ok).toBe(false)
    expect(grade(q(23), { ...july, tools: [], answer: 'El ERP no dispone de datos de presupuesto.' }).why).toMatch(/herramienta.*la cifra no es/)
    expect(grade(q(6), { error: 'ai_failed' }).ok).toBe(false)
  })
})
