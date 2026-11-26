import { FormEvent, useEffect, useMemo, useState } from 'react';
import { Check, Download, Edit3, Loader2, Plus, Printer, Save, Search, Share2, Trash2, WalletCards, X } from 'lucide-react';
import { Professor, ProfessorClass, ProfessorSettlement, ProfessorSettlementPayment, Shift, supabase } from '../lib/supabase';
import { money } from './reservas/reservasUtils';

type Tab = 'liquidacion' | 'historial';
type FilterStatus = 'pendientes' | 'liquidadas' | 'todas';

interface ProfessorForm { name: string; phone: string; email: string; commission_rate: string; notes: string; active: boolean }
const emptyForm: ProfessorForm = { name: '', phone: '', email: '', commission_rate: '0', notes: '', active: true };
const errorText = (message?: string, details?: string) => {
  if (message?.includes('invalid_admin_key')) return 'La clave de superadministrador es incorrecta.';
  if (message?.includes('professor_class_locked')) return 'La clase ya fue liquidada o anulada y no puede modificarse.';
  if (message?.includes('payment_exceeds_balance')) return 'El pago supera el saldo pendiente.';
  if (message?.includes('classes_required')) return 'Seleccione al menos una clase pendiente.';
  if (message?.includes('invalid_period')) return details || 'El período seleccionado no es válido.';
  if (message?.includes('professor_not_found')) return 'El profesor seleccionado no existe.';
  if (message?.includes('class_not_found')) return details || 'Una de las clases seleccionadas ya no existe.';
  if (message?.includes('class_wrong_professor')) return details || 'Una clase pertenece a otro profesor.';
  if (message?.includes('class_outside_period')) return details || 'Una clase está fuera del período seleccionado.';
  if (message?.includes('class_not_collected')) return details || 'Una clase todavía no está cobrada.';
  if (message?.includes('class_already_settled')) return details || 'Una de las clases ya fue liquidada.';
  if (message?.includes('duplicate_class_ids')) return details || 'La selección contiene la misma clase más de una vez.';
  if (message?.includes('invalid_settlement_classes')) return details || 'La selección contiene clases inválidas o repetidas.';
  return details || 'No se pudo completar la operación. Revise los datos e intente nuevamente.';
};

export default function Profesores({ shift }: { shift: Shift | null }) {
  const [tab, setTab] = useState<Tab>('liquidacion');
  const [professors, setProfessors] = useState<Professor[]>([]);
  const [classes, setClasses] = useState<ProfessorClass[]>([]);
  const [settlements, setSettlements] = useState<ProfessorSettlement[]>([]);
  const [payments, setPayments] = useState<ProfessorSettlementPayment[]>([]);
  const [search, setSearch] = useState('');
  const [professorFilter, setProfessorFilter] = useState('');
  const [status, setStatus] = useState<FilterStatus>('pendientes');
  const [from, setFrom] = useState('');
  const [to, setTo] = useState('');
  const [selected, setSelected] = useState<string[]>([]);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [form, setForm] = useState<ProfessorForm>(emptyForm);
  const [editing, setEditing] = useState<string | null>(null);
  const [showForm, setShowForm] = useState(false);
  const [paying, setPaying] = useState<ProfessorSettlement | null>(null);
  const [detail, setDetail] = useState<ProfessorSettlement | null>(null);

  const load = async () => {
    setLoading(true);
    const [p, c, s, pay] = await Promise.all([
      supabase.from('professors').select('*').order('name'),
      supabase.from('professor_classes').select('*').order('class_date', { ascending: false }),
      supabase.from('professor_settlements').select('*').order('created_at', { ascending: false }),
      supabase.from('professor_settlement_payments').select('*').order('created_at', { ascending: false }),
    ]);
    if (p.error || c.error || s.error || pay.error) setError('No se pudo cargar la información de profesores.');
    setProfessors((p.data as Professor[]) || []);
    setClasses((c.data as ProfessorClass[]) || []);
    setSettlements((s.data as ProfessorSettlement[]) || []);
    setPayments((pay.data as ProfessorSettlementPayment[]) || []);
    setLoading(false);
  };

  useEffect(() => { load(); }, []);

  const filteredProfessors = useMemo(() => professors.filter((p) => {
    const q = search.toLowerCase().trim();
    return !q || [p.name, p.phone, p.email].some((v) => v.toLowerCase().includes(q));
  }), [professors, search]);

  const filteredClasses = useMemo(() => classes
    .filter((c) => {
      const dateOk = (!from || c.class_date >= from) && (!to || c.class_date <= to);
      const professorOk = !professorFilter || c.professor_id === professorFilter;
      const statusOk = status === 'todas' || (status === 'pendientes' ? c.settlement_status === 'pendiente' : c.settlement_status === 'liquidada');
      return dateOk && professorOk && statusOk;
    })
    .sort((a, b) => `${a.class_date}T${a.class_time || '00:00'}`.localeCompare(`${b.class_date}T${b.class_time || '00:00'}`)), [classes, from, to, professorFilter, status]);

  const totals = useMemo(() => filteredClasses.reduce((a, c) => ({ gross: a.gross + Number(c.gross_amount), commission: a.commission + Number(c.commission_amount), pending: a.pending + (c.settlement_status === 'pendiente' ? Number(c.commission_amount) : 0) }), { gross: 0, commission: 0, pending: 0 }), [filteredClasses]);

  useEffect(() => {
    setSelected((current) => {
      const validIds = new Set(filteredClasses.filter((item) => item.settlement_status === 'pendiente').map((item) => item.id));
      const next = current.filter((id) => validIds.has(id));
      return next.length === current.length ? current : next;
    });
  }, [filteredClasses]);

  const saveProfessor = async (e: FormEvent) => {
    e.preventDefault();
    const rate = Number(form.commission_rate);
    if (!form.name.trim() || rate < 0 || rate > 100) { setError('Ingrese un nombre y una comisión entre 0 y 100.'); return; }
    setBusy(true); setError('');
    const payload = { name: form.name.trim(), phone: form.phone.trim(), email: form.email.trim(), commission_rate: rate, notes: form.notes.trim(), active: form.active, updated_at: new Date().toISOString() };
    const result = editing ? await supabase.from('professors').update(payload).eq('id', editing) : await supabase.from('professors').insert(payload);
    setBusy(false);
    if (result.error) { setError('No se pudo guardar el profesor.'); return; }
    setShowForm(false); setEditing(null); setForm(emptyForm); await load();
  };

  const editProfessor = (p: Professor) => { setEditing(p.id); setForm({ name: p.name, phone: p.phone, email: p.email, commission_rate: String(p.commission_rate), notes: p.notes, active: p.active }); setShowForm(true); };

  const toggleProfessor = async (p: Professor) => {
    setBusy(true); setError('');
    const { error: updateError } = await supabase.from('professors').update({ active: !p.active, updated_at: new Date().toISOString() }).eq('id', p.id);
    setBusy(false); if (updateError) setError('No se pudo cambiar el estado del profesor.'); else await load();
  };

  const toggleClass = (id: string) => {
    const item = classes.find((c) => c.id === id);
    if (!item || item.settlement_status !== 'pendiente') return;
    const next = selected.includes(id) ? selected.filter((x) => x !== id) : [...selected, id];
    const professorsSelected = new Set(classes.filter((c) => next.includes(c.id)).map((c) => c.professor_id));
    if (professorsSelected.size > 1) { setError('Una liquidación no puede mezclar profesores diferentes.'); return; }
    setError(''); setSelected(next);
  };

  const generateSettlement = async () => {
    if (!selected.length) { setError('Seleccione al menos una clase pendiente.'); return; }
    if (from && to && to < from) { setError('La fecha hasta no puede ser anterior a la fecha desde.'); return; }
    const selectedClasses = selected.map((id) => classes.find((c) => c.id === id)).filter((c): c is ProfessorClass => !!c);
    const professorIds = new Set(selectedClasses.map((c) => c.professor_id));
    const invalidClass = selectedClasses.find((c) => c.settlement_status !== 'pendiente' || c.collection_status !== 'pagada');
    if (professorIds.size !== 1) { setError('Una liquidación no puede mezclar profesores diferentes.'); return; }
    if (invalidClass) { setError(`La clase ${invalidClass.product_name} del ${invalidClass.class_date} no está lista para liquidar: estado de cobro ${invalidClass.collection_status}, estado de liquidación ${invalidClass.settlement_status}.`); return; }
    const first = selectedClasses[0];
    if (!first) { setError('No se encontraron las clases seleccionadas. Actualice la pantalla e intente nuevamente.'); return; }
    const dates = selectedClasses.map((c) => c.class_date).sort();
    const periodFrom = from || dates[0];
    const periodTo = to || dates[dates.length - 1];
    const outsideClass = selectedClasses.find((c) => c.class_date < periodFrom || c.class_date > periodTo);
    if (outsideClass) { setError(`La clase ${outsideClass.product_name} del ${outsideClass.class_date} está fuera del período ${periodFrom} al ${periodTo}. Quite la clase de la selección o ajuste las fechas del filtro.`); return; }
    setBusy(true); setError('');
    const { error: rpcError } = await supabase.rpc('generate_professor_settlement', { p_professor_id: first.professor_id, p_period_from: periodFrom, p_period_to: periodTo, p_class_ids: selected, p_user: shift?.user_name ?? '' });
    setBusy(false);
    if (rpcError) {
      console.error('Error generando liquidación de profesor', { message: rpcError.message, details: rpcError.details, hint: rpcError.hint, selected });
      setError(errorText(rpcError.message, rpcError.details));
      return;
    }
    setSelected([]); await load();
  };

  const exportClasses = (rows: ProfessorClass[], fileName: string) => {
    if (!rows.length) { setError('No hay clases para exportar.'); return; }
    const csv = [
      ['Fecha', 'Inicio', 'Fin', 'Alumno o grupo', 'Tipo de clase', 'Profesor', 'Producto', 'Importe', 'Comisión %', 'Importe profesor', 'Estado'].join(';'),
      ...rows.map((c) => [c.class_date, c.class_time?.slice(0, 5) || 'Sin registrar', c.class_end_time?.slice(0, 5) || 'Sin registrar', c.student_names || 'Sin registrar', c.class_type || 'Sin registrar', c.professor_name, `${c.product_name} x${c.quantity}`, Number(c.gross_amount).toFixed(2), Number(c.commission_rate).toFixed(2), Number(c.commission_amount).toFixed(2), c.settlement_status === 'liquidada' ? 'Liquidada' : 'Pendiente'].map((value) => `"${String(value).replace(/"/g, '""')}"`).join(';')),
    ].join('\n');
    const link = document.createElement('a');
    link.href = URL.createObjectURL(new Blob([`\ufeff${csv}`], { type: 'text/csv;charset=utf-8;' }));
    link.download = fileName;
    link.click();
    URL.revokeObjectURL(link.href);
  };

  const editClass = async (item: ProfessorClass) => {
    const key = window.prompt('Ingrese la clave de superadministrador');
    if (key === null) return;
    const professor = window.prompt('ID del profesor activo', item.professor_id);
    const date = window.prompt('Fecha de la clase (AAAA-MM-DD)', item.class_date);
    const gross = window.prompt('Importe bruto', String(item.gross_amount));
    const collected = window.prompt('Importe cobrado', String(item.collected_amount));
    const rate = window.prompt('Porcentaje de comisión', String(item.commission_rate));
    if (!professor || !date || gross === null || collected === null || rate === null) return;
    setBusy(true); setError('');
    const { error: rpcError } = await supabase.rpc('edit_professor_class', { p_admin_key: key, p_class_id: item.id, p_professor_id: professor, p_class_date: date, p_gross_amount: Number(gross), p_collected_amount: Number(collected), p_commission_rate: Number(rate) });
    setBusy(false); if (rpcError) { console.error('Error editando clase de profesor', rpcError); setError(errorText(rpcError.message, rpcError.details)); } else await load();
  };

  const deleteClass = async (item: ProfessorClass) => {
    const key = window.prompt('Ingrese la clave de superadministrador');
    if (key === null || !window.confirm('¿Eliminar este registro pendiente? La venta original no se modificará.')) return;
    setBusy(true); setError('');
    const { error: rpcError } = await supabase.rpc('delete_professor_class', { p_admin_key: key, p_class_id: item.id });
    setBusy(false); if (rpcError) { console.error('Error eliminando clase de profesor', rpcError); setError(errorText(rpcError.message, rpcError.details)); } else await load();
  };

  const settlementPayments = paying ? payments.filter((p) => p.settlement_id === paying.id) : [];

  return <div className="space-y-5">
    <div className="flex flex-wrap items-center justify-between gap-3">
      <div className="flex bg-white border border-slate-200 rounded-xl p-1 shadow-sm">
        <button onClick={() => setTab('liquidacion')} className={`px-4 py-2 rounded-lg text-sm font-semibold ${tab === 'liquidacion' ? 'bg-slate-900 text-white' : 'text-slate-600'}`}>Liquidación</button>
        <button onClick={() => setTab('historial')} className={`px-4 py-2 rounded-lg text-sm font-semibold ${tab === 'historial' ? 'bg-slate-900 text-white' : 'text-slate-600'}`}>Historial de Liquidaciones</button>
      </div>
      <button onClick={() => { setEditing(null); setForm(emptyForm); setShowForm(true); }} className="flex items-center gap-2 px-4 py-2.5 rounded-xl bg-sky-600 text-white font-semibold"><Plus size={18} /> Nuevo profesor</button>
    </div>
    {error && <div className="px-4 py-3 rounded-xl bg-red-50 border border-red-200 text-red-700 text-sm">{error}</div>}
    {loading ? <div className="flex justify-center py-16"><Loader2 className="animate-spin text-slate-400" /></div> : <>
      <section className="bg-white border border-slate-200 rounded-2xl p-4 shadow-sm">
        <div className="flex flex-wrap gap-3 items-center justify-between mb-4"><h3 className="font-bold text-slate-800">Profesores</h3><div className="relative"><Search size={16} className="absolute left-3 top-1/2 -translate-y-1/2 text-slate-400" /><input value={search} onChange={(e) => setSearch(e.target.value)} placeholder="Buscar nombre, teléfono o email" className="pl-9 pr-3 py-2 border rounded-lg text-sm w-72" /></div></div>
        <div className="grid md:grid-cols-2 xl:grid-cols-3 gap-3">{filteredProfessors.map((p) => <div key={p.id} className="border rounded-xl p-3 flex justify-between gap-3"><div><p className="font-bold">{p.name} <span className={`ml-1 text-[11px] px-2 py-1 rounded-full ${p.active ? 'bg-emerald-100 text-emerald-700' : 'bg-slate-100 text-slate-500'}`}>{p.active ? 'Activo' : 'Inactivo'}</span></p><p className="text-xs text-slate-500">{p.phone || 'Sin teléfono'} · {p.email || 'Sin email'}</p><p className="text-sm text-sky-700 font-semibold">Comisión: {p.commission_rate}%</p></div><div className="flex gap-1"><button onClick={() => editProfessor(p)} className="p-2 rounded-lg hover:bg-slate-100"><Edit3 size={16} /></button><button disabled={busy} onClick={() => toggleProfessor(p)} className="p-2 rounded-lg hover:bg-slate-100"><Check size={16} /></button></div></div>)}</div>
      </section>
      {tab === 'liquidacion' ? <section className="bg-white border border-slate-200 rounded-2xl shadow-sm overflow-hidden">
        <div className="p-4 border-b flex flex-wrap gap-3 items-end"><div><label className="block text-xs font-semibold text-slate-500">Desde</label><input type="date" value={from} onChange={(e) => setFrom(e.target.value)} className="px-3 py-2 border rounded-lg text-sm" /></div><div><label className="block text-xs font-semibold text-slate-500">Hasta</label><input type="date" value={to} onChange={(e) => setTo(e.target.value)} className="px-3 py-2 border rounded-lg text-sm" /></div><select value={professorFilter} onChange={(e) => setProfessorFilter(e.target.value)} className="px-3 py-2 border rounded-lg text-sm"><option value="">Todos los profesores</option>{professors.map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}</select><select value={status} onChange={(e) => setStatus(e.target.value as FilterStatus)} className="px-3 py-2 border rounded-lg text-sm"><option value="pendientes">Pendientes de liquidar</option><option value="liquidadas">Liquidadas</option><option value="todas">Todas</option></select><button onClick={() => exportClasses(filteredClasses, 'clases-profesores.csv')} className="px-3 py-2 rounded-lg border border-slate-300 text-slate-700 font-semibold"><Download size={15} className="inline mr-1" />Exportar</button><button disabled={busy || !selected.length} onClick={generateSettlement} className="ml-auto px-4 py-2 rounded-lg bg-emerald-600 text-white font-semibold disabled:bg-slate-300">Generar Liquidación ({selected.length})</button></div>
        <div className="grid grid-cols-3 gap-3 p-4 bg-slate-50"><div><p className="text-xs text-slate-500">Total facturado</p><p className="font-bold">{money(totals.gross)}</p></div><div><p className="text-xs text-slate-500">Total comisiones</p><p className="font-bold">{money(totals.commission)}</p></div><div><p className="text-xs text-slate-500">Sin liquidar</p><p className="font-bold text-amber-700">{money(totals.pending)}</p></div></div>
        {filteredClasses.length === 0 ? <p className="p-6 text-center text-sm text-slate-500">No hay clases para los filtros seleccionados. Si el período no tiene clases pendientes, no se puede generar una liquidación.</p> : <div className="overflow-x-auto"><table className="w-full text-sm min-w-[1500px]"><thead className="bg-slate-50 text-xs uppercase text-slate-500"><tr><th className="p-3"><input type="checkbox" checked={filteredClasses.filter((c) => c.settlement_status === 'pendiente').length > 0 && filteredClasses.filter((c) => c.settlement_status === 'pendiente').every((c) => selected.includes(c.id))} onChange={(e) => setSelected(e.target.checked ? filteredClasses.filter((c) => c.settlement_status === 'pendiente').map((c) => c.id) : [])} /></th><th className="p-3 text-left">Fecha</th><th className="p-3 text-left">Inicio</th><th className="p-3 text-left">Fin</th><th className="p-3 text-left">Alumno o grupo</th><th className="p-3 text-left">Tipo</th><th className="p-3 text-left">Profesor</th><th className="p-3 text-left">Producto</th><th className="p-3 text-right">Importe</th><th className="p-3 text-right">Cobrado</th><th className="p-3 text-right">Comisión</th><th className="p-3 text-right">Importe profesor</th><th className="p-3">Estado</th><th /></tr></thead><tbody>{filteredClasses.map((c) => <tr key={c.id} className="border-t"><td className="p-3"><input type="checkbox" disabled={c.settlement_status !== 'pendiente'} checked={selected.includes(c.id)} onChange={() => toggleClass(c.id)} /></td><td className="p-3">{c.class_date}</td><td className="p-3">{c.class_time?.slice(0, 5) || 'Sin registrar'}</td><td className="p-3">{c.class_end_time?.slice(0, 5) || 'Sin registrar'}</td><td className="p-3">{c.student_names || 'Sin registrar'}</td><td className="p-3">{c.class_type || 'Sin registrar'}</td><td className="p-3 font-semibold">{c.professor_name}</td><td className="p-3">{c.product_name} x{c.quantity}</td><td className="p-3 text-right">{money(c.gross_amount)}</td><td className="p-3 text-right">{money(c.collected_amount)}</td><td className="p-3 text-right">{c.commission_rate}%</td><td className="p-3 text-right font-bold">{money(c.commission_amount)}</td><td className="p-3">{c.settlement_status === 'liquidada' ? 'Liquidada' : c.collection_status === 'pagada' ? 'Pendiente' : 'No cobrada'}</td><td className="p-3"><div className="flex gap-1">{c.settlement_status === 'pendiente' && <><button onClick={() => editClass(c)} className="p-2 text-sky-700 hover:bg-sky-50 rounded"><Edit3 size={15} /></button><button onClick={() => deleteClass(c)} className="p-2 text-red-600 hover:bg-red-50 rounded"><Trash2 size={15} /></button></>}</div></td></tr>)}</tbody></table></div>}
      </section> : <section className="bg-white border border-slate-200 rounded-2xl shadow-sm overflow-hidden"><div className="p-4 font-bold">Liquidaciones generadas</div><div className="overflow-x-auto"><table className="w-full text-sm"><thead className="bg-slate-50 text-xs uppercase text-slate-500"><tr><th className="p-3 text-left">Número</th><th className="p-3 text-left">Profesor</th><th className="p-3">Período</th><th className="p-3 text-right">Comisión</th><th className="p-3 text-right">Pagado</th><th className="p-3">Estado</th><th /></tr></thead><tbody>{settlements.map((s) => { const balance = Number(s.total_commission) - Number(s.total_paid); return <tr key={s.id} className="border-t cursor-pointer hover:bg-slate-50" onClick={() => setDetail(s)}><td className="p-3 font-semibold text-sky-700">{s.settlement_number}</td><td className="p-3">{s.professor_name}</td><td className="p-3">{s.period_from} al {s.period_to}</td><td className="p-3 text-right">{money(s.total_commission)}</td><td className="p-3 text-right">{money(s.total_paid)} / {money(balance)}</td><td className="p-3">{settlementStatusLabel(s.status)}</td><td className="p-3" onClick={(e) => e.stopPropagation()}><button disabled={s.status === 'pagada' || !shift} onClick={() => setPaying(s)} className="px-3 py-1.5 rounded-lg bg-amber-500 text-white text-xs font-semibold disabled:bg-slate-300"><WalletCards size={14} className="inline mr-1" />Registrar pago</button></td></tr>})}</tbody></table></div></section>}
    </>}
    {showForm && <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4"><form onSubmit={saveProfessor} className="bg-white rounded-2xl p-6 w-full max-w-lg space-y-4"><div className="flex justify-between"><h3 className="text-lg font-bold">{editing ? 'Editar profesor' : 'Nuevo profesor'}</h3><button type="button" onClick={() => setShowForm(false)}><X /></button></div><input required placeholder="Nombre" value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} className="w-full px-3 py-2 border rounded-lg" /><div className="grid grid-cols-2 gap-3"><input placeholder="Teléfono" value={form.phone} onChange={(e) => setForm({ ...form, phone: e.target.value })} className="px-3 py-2 border rounded-lg" /><input type="email" placeholder="Email" value={form.email} onChange={(e) => setForm({ ...form, email: e.target.value })} className="px-3 py-2 border rounded-lg" /></div><input type="number" min="0" max="100" step="0.01" required placeholder="Comisión %" value={form.commission_rate} onChange={(e) => setForm({ ...form, commission_rate: e.target.value })} className="w-full px-3 py-2 border rounded-lg" /><textarea placeholder="Notas" value={form.notes} onChange={(e) => setForm({ ...form, notes: e.target.value })} className="w-full px-3 py-2 border rounded-lg" rows={3} /><label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={form.active} onChange={(e) => setForm({ ...form, active: e.target.checked })} /> Profesor activo</label><button disabled={busy} className="w-full py-3 rounded-xl bg-sky-600 text-white font-bold flex justify-center gap-2">{busy ? <Loader2 className="animate-spin" /> : <Save size={18} />}Guardar</button></form></div>}
    {paying && <PaymentModal settlement={paying} payments={settlementPayments} shift={shift} busy={busy} onClose={() => setPaying(null)} onDone={async () => { setPaying(null); await load(); }} onBusy={setBusy} onError={setError} />}
    {detail && <SettlementDetailModal settlement={detail} classes={classes} payments={payments} onClose={() => setDetail(null)} />}
  </div>;
}

const settlementStatusLabel = (status: ProfessorSettlement['status']) => status === 'pagada' ? 'Pagada' : status === 'pagada_parcial' ? 'Pagada parcialmente' : status === 'anulada' ? 'Anulada' : 'Pendiente de pago';

function SettlementDetailModal({ settlement, classes, payments, onClose }: { settlement: ProfessorSettlement; classes: ProfessorClass[]; payments: ProfessorSettlementPayment[]; onClose: () => void }) {
  const [shareMsg, setShareMsg] = useState('');
  const settlementClasses = classes.filter((c) => c.settlement_id === settlement.id).sort((a, b) => `${a.class_date}T${a.class_time || '00:00'}`.localeCompare(`${b.class_date}T${b.class_time || '00:00'}`));
  const settlementPayments = payments.filter((p) => p.settlement_id === settlement.id);
  const balance = Number(settlement.total_commission) - Number(settlement.total_paid);

  const shareText = [
    `Liquidación ${settlement.settlement_number}`,
    `Profesor: ${settlement.professor_name}`,
    `Período: ${settlement.period_from} al ${settlement.period_to}`,
    `Total facturado: ${money(settlement.total_gross)}`,
    `Comisión del profesor: ${money(settlement.total_commission)}`,
    `Pagado: ${money(settlement.total_paid)} · Saldo: ${money(balance)}`,
    `Estado: ${settlementStatusLabel(settlement.status)}`,
    `Clases incluidas: ${settlementClasses.length}`,
  ].join('\n');

  const printDetail = () => {
    const esc = (value: unknown) => String(value ?? '').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
    const rows = settlementClasses.map((c) => `<tr><td>${esc(c.class_date)}</td><td>${esc(c.class_time?.slice(0, 5) || 'Sin registrar')}</td><td>${esc(c.class_end_time?.slice(0, 5) || 'Sin registrar')}</td><td>${esc(c.student_names || 'Sin registrar')}</td><td>${esc(c.class_type || 'Sin registrar')}</td><td>${esc(c.product_name)} x${c.quantity}</td><td style="text-align:right">${money(c.gross_amount)}</td><td style="text-align:right">${money(c.commission_amount)}</td></tr>`).join('');
    const paymentRows = settlementPayments.map((p) => `<tr><td>${esc(p.payment_date)}</td><td>${esc(p.payment_method === 'transferencia' ? 'Transferencia' : 'Efectivo')}</td><td>${esc(p.notes)}</td><td style="text-align:right">${money(p.amount)}</td></tr>`).join('');
    const win = window.open('', '_blank', 'width=900,height=700');
    if (!win) { setShareMsg('No se pudo abrir la ventana de impresión. Verifique que el navegador permita ventanas emergentes.'); return; }
    win.document.write(`<!DOCTYPE html><html lang="es"><head><meta charset="utf-8"><title>Liquidación ${esc(settlement.settlement_number)}</title><style>body{font-family:Arial,Helvetica,sans-serif;margin:32px;color:#0f172a}h1{font-size:20px;margin:0 0 4px}h2{font-size:14px;margin:24px 0 8px}.muted{color:#64748b;font-size:12px;margin:0 0 16px}table{width:100%;border-collapse:collapse;font-size:12px}th,td{border-bottom:1px solid #e2e8f0;padding:6px 8px;text-align:left}th{text-align:left;background:#f1f5f9}td.num,th.num{text-align:right}.totals{margin-top:16px;font-size:13px}.totals div{display:flex;justify-content:space-between;max-width:340px;margin-left:auto;padding:4px 0}.totals .strong{font-weight:bold;border-top:1px solid #cbd5e1}@media print{.no-print{display:none}}</style></head><body><h1>Liquidación de clases ${esc(settlement.settlement_number)}</h1><p class="muted">Profesor: ${esc(settlement.professor_name)} · Período: ${esc(settlement.period_from)} al ${esc(settlement.period_to)} · Estado: ${esc(settlementStatusLabel(settlement.status))}</p><h2>Clases liquidadas</h2><table><thead><tr><th>Fecha</th><th>Inicio</th><th>Fin</th><th>Alumno o grupo</th><th>Tipo</th><th>Producto</th><th class="num">Importe</th><th class="num">Importe profesor</th></tr></thead><tbody>${rows}</tbody></table><div class="totals"><div><span>Total facturado</span><span>${money(settlement.total_gross)}</span></div><div><span>Comisión del profesor</span><span>${money(settlement.total_commission)}</span></div><div><span>Pagado</span><span>${money(settlement.total_paid)}</span></div><div class="strong"><span>Saldo</span><span>${money(balance)}</span></div></div>${settlementPayments.length ? `<h2>Pagos registrados</h2><table><thead><tr><th>Fecha</th><th>Forma de pago</th><th>Notas</th><th class="num">Importe</th></tr></thead><tbody>${paymentRows}</tbody></table>` : ''}<p class="muted">Emitido el ${new Date().toLocaleString('es-AR')}</p><button class="no-print" onclick="window.print()" style="margin-top:24px;padding:10px 20px;font-size:14px;cursor:pointer">Imprimir</button></body></html>`);
    win.document.close();
  };

  const shareDetail = async () => {
    if (navigator.share) {
      try { await navigator.share({ title: `Liquidación ${settlement.settlement_number}`, text: shareText }); setShareMsg(''); return; } catch { /* cancelado por el usuario */ return; }
    }
    try { await navigator.clipboard.writeText(shareText); setShareMsg('El resumen de la liquidación se copió al portapapeles.'); } catch { setShareMsg('El navegador no permite compartir desde esta pantalla.'); }
  };

  const downloadCsv = () => {
    const csv = [
      [`Liquidación ${settlement.settlement_number}`, `Profesor: ${settlement.professor_name}`, `Período: ${settlement.period_from} al ${settlement.period_to}`, `Estado: ${settlementStatusLabel(settlement.status)}`].join(' '),
      '',
      ['Fecha', 'Inicio', 'Fin', 'Alumno o grupo', 'Tipo de clase', 'Producto', 'Importe', 'Comisión %', 'Importe profesor'].join(';'),
      ...settlementClasses.map((c) => [c.class_date, c.class_time?.slice(0, 5) || 'Sin registrar', c.class_end_time?.slice(0, 5) || 'Sin registrar', c.student_names || 'Sin registrar', c.class_type || 'Sin registrar', `${c.product_name} x${c.quantity}`, Number(c.gross_amount).toFixed(2), Number(c.commission_rate).toFixed(2), Number(c.commission_amount).toFixed(2)].map((value) => `"${String(value).replace(/"/g, '""')}"`).join(';')),
      ['', '', '', '', '', 'Total facturado', Number(settlement.total_gross).toFixed(2), 'Comisión', Number(settlement.total_commission).toFixed(2)].map((value) => `"${String(value).replace(/"/g, '""')}"`).join(';'),
      '',
      ['Pagos registrados', 'Fecha', 'Forma de pago', 'Importe'].join(';'),
      ...settlementPayments.map((p) => ['', p.payment_date, p.payment_method === 'transferencia' ? 'Transferencia' : 'Efectivo', Number(p.amount).toFixed(2)].map((value) => `"${String(value).replace(/"/g, '""')}"`).join(';')),
    ].join('\n');
    const link = document.createElement('a');
    link.href = URL.createObjectURL(new Blob([`\ufeff${csv}`], { type: 'text/csv;charset=utf-8;' }));
    link.download = `${settlement.settlement_number}.csv`;
    link.click();
    URL.revokeObjectURL(link.href);
  };

  return <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4" onClick={onClose}><div className="bg-white rounded-2xl w-full max-w-4xl max-h-[90vh] overflow-y-auto shadow-xl" onClick={(e) => e.stopPropagation()}>
    <div className="p-5 border-b flex flex-wrap items-start justify-between gap-3">
      <div>
        <h3 className="text-lg font-bold text-slate-800">Liquidación {settlement.settlement_number}</h3>
        <p className="text-sm text-slate-500">{settlement.professor_name} · {settlement.period_from} al {settlement.period_to} · {settlementStatusLabel(settlement.status)}</p>
      </div>
      <button onClick={onClose} className="p-2 rounded-lg hover:bg-slate-100"><X size={18} /></button>
    </div>
    <div className="p-5 space-y-5">
      <div className="grid grid-cols-2 md:grid-cols-4 gap-3">
        <div className="border rounded-xl p-3"><p className="text-xs text-slate-500">Total facturado</p><p className="font-bold">{money(settlement.total_gross)}</p></div>
        <div className="border rounded-xl p-3"><p className="text-xs text-slate-500">Comisión del profesor</p><p className="font-bold">{money(settlement.total_commission)}</p></div>
        <div className="border rounded-xl p-3"><p className="text-xs text-slate-500">Pagado</p><p className="font-bold text-emerald-700">{money(settlement.total_paid)}</p></div>
        <div className="border rounded-xl p-3"><p className="text-xs text-slate-500">Saldo</p><p className={`font-bold ${balance > 0 ? 'text-amber-700' : 'text-slate-800'}`}>{money(balance)}</p></div>
      </div>
      <div>
        <h4 className="text-sm font-bold text-slate-700 mb-2">Clases incluidas ({settlementClasses.length})</h4>
        {settlementClasses.length ? <div className="overflow-x-auto border rounded-xl"><table className="w-full text-sm min-w-[820px]"><thead className="bg-slate-50 text-xs uppercase text-slate-500"><tr><th className="p-3 text-left">Fecha</th><th className="p-3 text-left">Inicio</th><th className="p-3 text-left">Fin</th><th className="p-3 text-left">Alumno o grupo</th><th className="p-3 text-left">Tipo</th><th className="p-3 text-left">Producto</th><th className="p-3 text-right">Importe</th><th className="p-3 text-right">Importe profesor</th></tr></thead><tbody>{settlementClasses.map((c) => <tr key={c.id} className="border-t"><td className="p-3">{c.class_date}</td><td className="p-3">{c.class_time?.slice(0, 5) || 'Sin registrar'}</td><td className="p-3">{c.class_end_time?.slice(0, 5) || 'Sin registrar'}</td><td className="p-3">{c.student_names || 'Sin registrar'}</td><td className="p-3">{c.class_type || 'Sin registrar'}</td><td className="p-3">{c.product_name} x{c.quantity}</td><td className="p-3 text-right">{money(c.gross_amount)}</td><td className="p-3 text-right font-semibold">{money(c.commission_amount)}</td></tr>)}</tbody></table></div> : <p className="text-sm text-slate-500">No hay clases asociadas a esta liquidación.</p>}
      </div>
      <div>
        <h4 className="text-sm font-bold text-slate-700 mb-2">Pagos registrados ({settlementPayments.length})</h4>
        {settlementPayments.length ? <div className="overflow-x-auto border rounded-xl"><table className="w-full text-sm"><thead className="bg-slate-50 text-xs uppercase text-slate-500"><tr><th className="p-3 text-left">Fecha</th><th className="p-3 text-left">Forma de pago</th><th className="p-3 text-left">Notas</th><th className="p-3 text-left">Registrado por</th><th className="p-3 text-right">Importe</th></tr></thead><tbody>{settlementPayments.map((p) => <tr key={p.id} className="border-t"><td className="p-3">{p.payment_date}</td><td className="p-3">{p.payment_method === 'transferencia' ? 'Transferencia' : 'Efectivo'}</td><td className="p-3">{p.notes || '—'}</td><td className="p-3">{p.user_name || '—'}</td><td className="p-3 text-right">{money(p.amount)}</td></tr>)}</tbody></table></div> : <p className="text-sm text-slate-500">Todavía no se registraron pagos para esta liquidación.</p>}
      </div>
      {shareMsg && <p className="text-sm text-sky-700">{shareMsg}</p>}
      <div className="flex flex-wrap gap-3 pt-1">
        <button onClick={printDetail} className="flex items-center gap-2 px-4 py-2.5 rounded-xl bg-slate-900 text-white font-semibold"><Printer size={17} /> Imprimir</button>
        <button onClick={shareDetail} className="flex items-center gap-2 px-4 py-2.5 rounded-xl bg-sky-600 text-white font-semibold"><Share2 size={17} /> Compartir</button>
        <button onClick={downloadCsv} className="flex items-center gap-2 px-4 py-2.5 rounded-xl border border-slate-300 text-slate-700 font-semibold"><Download size={17} /> Descargar CSV</button>
      </div>
    </div>
  </div></div>;
}

function PaymentModal({ settlement, payments, shift, busy, onClose, onDone, onBusy, onError }: { settlement: ProfessorSettlement; payments: ProfessorSettlementPayment[]; shift: Shift | null; busy: boolean; onClose: () => void; onDone: () => Promise<void>; onBusy: (value: boolean) => void; onError: (value: string) => void }) {
  const [amount, setAmount] = useState(String(Number(settlement.total_commission) - Number(settlement.total_paid)));
  const [method, setMethod] = useState<'efectivo' | 'transferencia'>('efectivo');
  const [date, setDate] = useState(new Date().toISOString().slice(0, 10));
  const [notes, setNotes] = useState('');
  const submit = async () => {
    if (!shift || Number(amount) <= 0) return onError('Ingrese un importe válido y mantenga la caja abierta.');
    onBusy(true); onError('');
    const { error } = await supabase.rpc('register_professor_payment', { p_settlement_id: settlement.id, p_amount: Number(amount), p_payment_date: date, p_payment_method: method, p_notes: notes, p_user: shift.user_name, p_shift_id: shift.id });
    onBusy(false); if (error) { console.error('Error registrando pago de profesor', error); return onError(errorText(error.message, error.details)); } await onDone();
  };
  return <div className="fixed inset-0 z-50 bg-slate-900/60 flex items-center justify-center p-4"><div className="bg-white rounded-2xl p-6 w-full max-w-md space-y-4"><div className="flex justify-between"><h3 className="font-bold">Registrar pago · {settlement.professor_name}</h3><button onClick={onClose}><X /></button></div><p className="text-sm text-slate-500">Saldo: {money(Number(settlement.total_commission) - Number(settlement.total_paid))}</p><input type="number" min="0.01" step="0.01" value={amount} onChange={(e) => setAmount(e.target.value)} className="w-full px-3 py-2 border rounded-lg" /><div className="grid grid-cols-2 gap-3"><input type="date" value={date} onChange={(e) => setDate(e.target.value)} className="px-3 py-2 border rounded-lg" /><select value={method} onChange={(e) => setMethod(e.target.value as 'efectivo' | 'transferencia')} className="px-3 py-2 border rounded-lg"><option value="efectivo">Efectivo</option><option value="transferencia">Transferencia</option></select></div><textarea placeholder="Notas" value={notes} onChange={(e) => setNotes(e.target.value)} className="w-full px-3 py-2 border rounded-lg" /><p className="text-xs text-slate-500">Pagos registrados: {payments.length}</p><button disabled={busy} onClick={submit} className="w-full py-3 rounded-xl bg-amber-600 text-white font-bold disabled:bg-slate-300">Confirmar pago</button></div></div>;
}
