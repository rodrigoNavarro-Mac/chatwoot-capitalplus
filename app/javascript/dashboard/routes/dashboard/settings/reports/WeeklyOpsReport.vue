<script setup>
import { ref, computed, nextTick, watch, onBeforeUnmount } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { useMapGetter } from 'dashboard/composables/store';
import WeeklyOpsReportsAPI from 'dashboard/api/weeklyOpsReports';
import {
  downloadBlobFile,
  downloadCsvFile,
} from 'dashboard/helper/downloadHelper';
import ReportHeader from './components/ReportHeader.vue';
import FunnelStageMeter from './components/FunnelStageMeter.vue';
import ReportMetricCard from './components/ReportMetricCard.vue';
import ReportBrandingPanel from './components/ReportBrandingPanel.vue';
import CardAnalysisNote from './components/CardAnalysisNote.vue';
// Fork: Chart.js (no @chatwoot/viz) para poder exportar la grafica a imagen (toBase64Image) en el PDF
import BarChart from 'shared/components/charts/ChartJsBarChart.vue';
import LineChart from 'shared/components/charts/LineChart.vue';
import Spinner from 'shared/components/Spinner.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import PaginationFooter from 'dashboard/components-next/pagination/PaginationFooter.vue';

const { t } = useI18n();

const inboxes = useMapGetter('inboxes/getInboxes');

const STAGE_ICONS = {
  lead_created: 'i-lucide-users',
  lead_contacted: 'i-lucide-message-circle',
  deal_created: 'i-lucide-handshake',
  visit_effective: 'i-lucide-map-pin',
  closed_won: 'i-lucide-trophy',
};
const STAGE_TAPER = {
  lead_created: 100,
  lead_contacted: 92,
  deal_created: 84,
  visit_effective: 80,
  closed_won: 76,
};

const toDateInputValue = date => date.toISOString().slice(0, 10);

// Por defecto, la última semana lunes-domingo ya cerrada.
const defaultRange = () => {
  const now = new Date();
  const day = now.getDay();
  const diffToLastMonday = day === 0 ? 13 : day + 6;
  const since = new Date(now);
  since.setDate(now.getDate() - diffToLastMonday);
  const until = new Date(since);
  until.setDate(since.getDate() + 6);
  return { since: toDateInputValue(since), until: toDateInputValue(until) };
};

const filters = ref({ inboxId: '', periodType: 'week', ...defaultRange() });

// Valores solo para los pickers de mes/trimestre — filters.since/until siguen siendo la fuente de
// verdad que consume canGenerate/fetchOrGenerate/loadExistingReport sin cambios.
const pad2 = value => String(value).padStart(2, '0');

const defaultMonthValue = () => {
  const now = new Date();
  const lastClosedMonth = new Date(now.getFullYear(), now.getMonth() - 1, 1);
  return `${lastClosedMonth.getFullYear()}-${pad2(lastClosedMonth.getMonth() + 1)}`;
};

const defaultQuarter = () => {
  const now = new Date();
  const currentQuarter = Math.floor(now.getMonth() / 3) + 1;
  return currentQuarter === 1
    ? { year: now.getFullYear() - 1, quarter: 4 }
    : { year: now.getFullYear(), quarter: currentQuarter - 1 };
};

const monthValue = ref(defaultMonthValue());
const quarterDefaults = defaultQuarter();
const quarterYear = ref(quarterDefaults.year);
const quarterNumber = ref(quarterDefaults.quarter);

const applyMonthRange = () => {
  const [year, month] = monthValue.value.split('-').map(Number);
  filters.value.since = toDateInputValue(new Date(year, month - 1, 1));
  filters.value.until = toDateInputValue(new Date(year, month, 0));
};

const applyQuarterRange = () => {
  const startMonth = (quarterNumber.value - 1) * 3;
  filters.value.since = toDateInputValue(
    new Date(quarterYear.value, startMonth, 1)
  );
  filters.value.until = toDateInputValue(
    new Date(quarterYear.value, startMonth + 3, 0)
  );
};

watch(
  () => filters.value.periodType,
  periodType => {
    if (periodType === 'month') applyMonthRange();
    else if (periodType === 'quarter') applyQuarterRange();
    else Object.assign(filters.value, defaultRange());
  }
);
watch(monthValue, () => {
  if (filters.value.periodType === 'month') applyMonthRange();
});
watch([quarterYear, quarterNumber], () => {
  if (filters.value.periodType === 'quarter') applyQuarterRange();
});

const isLoading = ref(false);
const report = ref(null);
const isDownloading = ref(false);
const isDownloadingLeadsExport = ref(false);

const contactTimeChartRef = ref(null);
const cadenceChartRef = ref(null);
const leadsTimelineChartRef = ref(null);
const channelComparisonChartRef = ref(null);
const qualityBySourceChartRef = ref(null);
const conversionTotalsChartRef = ref(null);

const isCompleteDate = value => /^\d{4}-\d{2}-\d{2}$/.test(value);
const canGenerate = computed(
  () =>
    !!filters.value.inboxId &&
    isCompleteDate(filters.value.since) &&
    isCompleteDate(filters.value.until)
);

// Todo el negocio opera desde CDMX (México no tiene horario de verano desde 2022, offset -06:00
// fijo) -- mismo criterio que RevenueIntelligenceReport.vue/SalesFunnelReport.vue, para que
// "mismo mes/semana" signifique el mismo rango exacto en los 3 reportes de ventas. Antes este
// archivo anclaba a "Z" (UTC literal) en vez de "-06:00": un mes "completo" empezaba y terminaba
// 6 horas antes de medianoche CDMX real, dejando fuera actividad de la última tarde/noche del mes
// e incluyendo la tarde/noche anterior al inicio -- mismo rango nominal ("septiembre"), número de
// leads distinto que Overview/Marketing/Sales Funnel para el mismo desarrollo (bug real
// confirmado 2026-10-09: 117 vs 114 leads de Fuego en septiembre, usando Z vs -06:00).
const toUnixSeconds = (dateValue, endOfDay = false) => {
  const time = endOfDay ? '23:59:59' : '00:00:00';
  return Math.floor(
    new Date(`${dateValue}T${time}-06:00`).getTime() / 1000
  ).toString();
};

const kpis = computed(() => report.value?.kpis || null);

const contactTimeChartData = computed(() => {
  const current = kpis.value?.contact_time || {};
  const previous = kpis.value?.comparison?.contact_time || {};
  return {
    labels: [
      t('WEEKLY_OPS_REPORTS.CONTACT_TIME.FIRST_RESPONSE'),
      t('WEEKLY_OPS_REPORTS.CONTACT_TIME.REPLY_TIME'),
    ],
    datasets: [
      {
        label: t('WEEKLY_OPS_REPORTS.CHART.CURRENT_PERIOD'),
        backgroundColor: '#1f77b4',
        data: [current.first_response || 0, current.reply_time || 0],
      },
      {
        label: t('WEEKLY_OPS_REPORTS.CHART.PREVIOUS_PERIOD'),
        backgroundColor: '#c7c7c7',
        data: [previous.first_response || 0, previous.reply_time || 0],
      },
    ],
  };
});

const sumCounts = counts =>
  Object.values(counts || {}).reduce((sum, count) => sum + count, 0);

const discardReasonsTotal = computed(() =>
  sumCounts(kpis.value?.zoho_leads?.discard_reasons)
);

// Los descartes se muestran en dos poblaciones (leads que llegaron en el periodo vs. leads de
// periodos anteriores que se descartaron dentro de él) — ver
// V2::Reports::ZohoLeadsMetrics#discard_breakdown: mezclarlos infla el descarte "del periodo" con
// limpieza de base vieja. Un reporte generado antes del cambio no trae las llaves separadas, así
// que en ese caso se cae a una sola tabla con el total combinado de siempre.
const discardSections = computed(() => {
  const zohoLeads = kpis.value?.zoho_leads || {};
  const newReasons = zohoLeads.discard_reasons_new;
  const followUpReasons = zohoLeads.discard_reasons_follow_up;

  if (!newReasons && !followUpReasons) {
    return [
      {
        key: 'all',
        title: null,
        reasons: zohoLeads.discard_reasons || {},
        total: discardReasonsTotal.value,
      },
    ];
  }

  return [
    {
      key: 'new',
      title: t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.DISCARD_NEW_TITLE', {
        count: sumCounts(newReasons),
      }),
      reasons: newReasons || {},
      total: sumCounts(newReasons),
    },
    {
      key: 'follow_up',
      title: t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.DISCARD_FOLLOW_UP_TITLE', {
        count: sumCounts(followUpReasons),
      }),
      reasons: followUpReasons || {},
      total: sumCounts(followUpReasons),
    },
  ];
});

const percentOf = (count, total) =>
  total > 0 ? `${((count / total) * 100).toFixed(1)}%` : '0%';

// by_owner_new (leads NUEVOS del periodo por dueño en Zoho) es más reciente que by_owner (leads
// nuevos + leads viejos solo tocados/reasignados en el periodo) — ver
// V2::Reports::ZohoLeadsMetrics#summary. Mostrar solo by_owner sin separar infló a un asesor real
// a 440 "leads" cuando Zoho solo le había asignado 156 nuevos ese mes. Un reporte generado antes
// del cambio no trae by_owner_new, así que en ese caso la columna de nuevos se muestra vacía en
// vez de inventar un número.
const ownerDistributionRows = computed(() => {
  const zohoLeads = kpis.value?.zoho_leads || {};
  const touched = zohoLeads.by_owner || {};
  const fresh = zohoLeads.by_owner_new;

  const owners = Array.from(
    new Set([...Object.keys(touched), ...Object.keys(fresh || {})])
  );

  return owners
    .map(owner => ({
      owner,
      newCount: fresh ? fresh[owner] || 0 : null,
      touchedCount: touched[owner] || 0,
    }))
    .sort(
      (a, b) => (b.newCount ?? b.touchedCount) - (a.newCount ?? a.touchedCount)
    );
});

const formatDuration = seconds => {
  if (seconds === null || seconds === undefined) return '—';
  return `${Math.floor(seconds / 60)}m ${seconds % 60}s`;
};

const formatRecoveryHours = hours => {
  if (hours === null || hours === undefined) return '—';
  if (hours < 24) return `${hours}h`;
  return `${Math.round((hours / 24) * 10) / 10}d`;
};

const cadenceChartData = computed(() => {
  const byStatus = kpis.value?.cadences?.by_status || {};
  const labels = Object.keys(byStatus);
  return {
    labels,
    datasets: [
      {
        label: t('WEEKLY_OPS_REPORTS.CADENCES.BY_STATUS'),
        backgroundColor: '#ff7f0e',
        data: labels.map(label => byStatus[label]),
      },
    ],
  };
});

const TIMELINE_TITLE_KEYS = {
  day: 'WEEKLY_OPS_REPORTS.LEADS_TIMELINE.TITLE_DAY',
  week: 'WEEKLY_OPS_REPORTS.LEADS_TIMELINE.TITLE_WEEK',
  month: 'WEEKLY_OPS_REPORTS.LEADS_TIMELINE.TITLE_MONTH',
};

const leadsTimelineTitle = computed(() => {
  const granularity = kpis.value?.zoho_leads_timeline?.granularity || 'day';
  return t(TIMELINE_TITLE_KEYS[granularity] || TIMELINE_TITLE_KEYS.day);
});

// Los labels del timeline ya vienen formateados para mostrar ("03/08"), así que el día de la
// semana real se resuelve aparte a partir de `dates` (ISO) para pintar sábado/domingo distinto —
// mismo objetivo visual que las líneas verticales punteadas del reporte viejo, sin depender de
// chartjs-plugin-annotation (no está instalado en este proyecto).
const isWeekendDate = dateValue => {
  if (!dateValue) return false;
  const day = new Date(`${dateValue}T00:00:00Z`).getUTCDay();
  return day === 0 || day === 6;
};

const leadsTimelineChartData = computed(() => {
  const timeline = kpis.value?.zoho_leads_timeline || {
    labels: [],
    counts: [],
    dates: [],
  };
  const isDayGranularity =
    (kpis.value?.zoho_leads_timeline?.granularity || 'day') === 'day';
  const pointBackgroundColor = isDayGranularity
    ? timeline.labels.map((_, index) =>
        isWeekendDate(timeline.dates?.[index]) ? '#d62728' : '#2ca02c'
      )
    : '#2ca02c';
  return {
    labels: timeline.labels,
    datasets: [
      {
        label: leadsTimelineTitle.value,
        borderColor: '#2ca02c',
        backgroundColor: '#2ca02c',
        pointBackgroundColor,
        fill: false,
        data: timeline.counts,
      },
    ],
  };
});

const channelComparisonChartData = computed(() => {
  const current = kpis.value?.zoho_leads?.by_source || {};
  const previous = kpis.value?.comparison?.zoho_leads?.by_source || {};
  const labels = [
    ...new Set([...Object.keys(current), ...Object.keys(previous)]),
  ];
  return {
    labels,
    datasets: [
      {
        label: t('WEEKLY_OPS_REPORTS.CHART.CURRENT_PERIOD'),
        backgroundColor: '#1f77b4',
        data: labels.map(label => current[label] || 0),
      },
      {
        label: t('WEEKLY_OPS_REPORTS.CHART.PREVIOUS_PERIOD'),
        backgroundColor: '#c7c7c7',
        data: labels.map(label => previous[label] || 0),
      },
    ],
  };
});

const qualityBySourceChartData = computed(() => {
  const bySource = kpis.value?.zoho_leads?.quality_by_source || {};
  const labels = Object.keys(bySource);
  return {
    labels,
    datasets: [
      {
        label: t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.LEADS'),
        backgroundColor: '#c7c7c7',
        data: labels.map(label => bySource[label]?.total || 0),
      },
      {
        label: t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.CONTACTED'),
        backgroundColor: '#2ca02c',
        data: labels.map(label => bySource[label]?.quality || 0),
      },
    ],
  };
});

// Total del desarrollo, no por asesor — el "Owner" en Zoho no necesariamente refleja qué asesor
// de Chatwoot atendió al cliente, así que desglosar por dueño daba una lectura equivocada de quién
// "convierte más" (ver V2::Reports::ZohoLeadsMetrics#conversion_totals).
const conversionTotalsChartData = computed(() => {
  const totals = kpis.value?.conversion_totals;
  if (!totals) return { labels: [], datasets: [] };

  return {
    labels: [
      t('WEEKLY_OPS_REPORTS.CONVERSION_BY_OWNER.CONVERTED'),
      t('WEEKLY_OPS_REPORTS.CONVERSION_BY_OWNER.LOST'),
    ],
    datasets: [
      {
        backgroundColor: ['#2ca02c', '#d62728'],
        data: [totals.converted, totals.lost],
      },
    ],
  };
});

// El backend deja el reporte en "pending" y arma los KPIs + análisis de IA en segundo plano (ver
// Reports::GenerateOnDemandWeeklyOpsReportJob) porque esa llamada al LLM ya no cabe de forma
// confiable en los 15s del timeout de un request HTTP normal. Mientras esté "pending" se hace
// polling a GET .../weekly_ops_reports/:id hasta que quede "completed" o "failed".
const POLL_INTERVAL_MS = 3000;
let pollTimeoutId = null;

const stopPolling = () => {
  if (pollTimeoutId) {
    clearTimeout(pollTimeoutId);
    pollTimeoutId = null;
  }
};

const pollReport = async () => {
  if (!report.value || report.value.status !== 'pending') return;

  try {
    const response = await WeeklyOpsReportsAPI.getReport(
      filters.value.inboxId,
      report.value.id
    );
    report.value = response.data;
  } catch (error) {
    // Silencioso: reintenta en el siguiente tick en vez de tumbar el polling por un fallo puntual.
  }

  if (report.value?.status === 'pending') {
    pollTimeoutId = setTimeout(pollReport, POLL_INTERVAL_MS);
    return;
  }

  isLoading.value = false;
  if (report.value?.status === 'failed') {
    useAlert(t('WEEKLY_OPS_REPORTS.ERRORS.GENERATE'));
  }
};

onBeforeUnmount(stopPolling);

// Si ya existe un reporte generado para el inbox, el rango de fechas y el tipo de periodo
// seleccionados, lo precarga en vez de dejar la pantalla vacía esperando a que el usuario le dé
// "Generar reporte" de nuevo.
const loadExistingReport = async () => {
  stopPolling();
  report.value = null;
  if (!canGenerate.value) return;

  isLoading.value = true;
  try {
    const { data } = await WeeklyOpsReportsAPI.getReports(
      filters.value.inboxId
    );
    const match = data.find(
      existing =>
        existing.period_start === filters.value.since &&
        existing.period_end === filters.value.until &&
        existing.period_type === filters.value.periodType &&
        existing.status === 'completed'
    );
    if (match) {
      const response = await WeeklyOpsReportsAPI.getReport(
        filters.value.inboxId,
        match.id
      );
      report.value = response.data;
    }
  } catch (error) {
    // Silencioso: si falla la precarga, el usuario igual puede generar manualmente.
  } finally {
    isLoading.value = false;
  }
};

watch(
  () => [
    filters.value.inboxId,
    filters.value.since,
    filters.value.until,
    filters.value.periodType,
  ],
  loadExistingReport
);

const fetchOrGenerate = async () => {
  if (!canGenerate.value) return;

  stopPolling();
  isLoading.value = true;
  try {
    const response = await WeeklyOpsReportsAPI.generateReport(
      filters.value.inboxId,
      {
        since: toUnixSeconds(filters.value.since),
        until: toUnixSeconds(filters.value.until, true),
        periodType: filters.value.periodType,
      }
    );
    report.value = response.data;
    if (report.value.status === 'pending') {
      pollTimeoutId = setTimeout(pollReport, POLL_INTERVAL_MS);
    } else {
      isLoading.value = false;
    }
  } catch (error) {
    useAlert(t('WEEKLY_OPS_REPORTS.ERRORS.GENERATE'));
    isLoading.value = false;
  }
};

const downloadPdf = async () => {
  if (!report.value) return;

  isDownloading.value = true;
  try {
    await nextTick();
    // Mismo orden que las cards en pantalla — PDF/DOCX insertan cada gráfica en el orden que
    // llega este array, y usan `key` (no el título, que está traducido) para encontrar el
    // mini-análisis de IA correspondiente en report.card_analyses.
    const chartImages = [
      leadsTimelineChartRef.value?.chart && {
        key: 'leads_timeline',
        title: leadsTimelineTitle.value,
        data_url: leadsTimelineChartRef.value.chart.toBase64Image(),
      },
      contactTimeChartRef.value?.chart && {
        key: 'contact_time',
        title: t('WEEKLY_OPS_REPORTS.CONTACT_TIME.TITLE'),
        data_url: contactTimeChartRef.value.chart.toBase64Image(),
      },
      conversionTotalsChartRef.value?.chart && {
        key: 'conversion_totals',
        title: t('WEEKLY_OPS_REPORTS.CONVERSION_BY_OWNER.TITLE'),
        data_url: conversionTotalsChartRef.value.chart.toBase64Image(),
      },
      qualityBySourceChartRef.value?.chart && {
        key: 'quality_by_source',
        title: t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.QUALITY_BY_SOURCE_TITLE'),
        data_url: qualityBySourceChartRef.value.chart.toBase64Image(),
      },
      channelComparisonChartRef.value?.chart && {
        key: 'channel_comparison',
        title: t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.CHANNEL_COMPARISON_TITLE'),
        data_url: channelComparisonChartRef.value.chart.toBase64Image(),
      },
      cadenceChartRef.value?.chart && {
        key: 'cadences',
        title: t('WEEKLY_OPS_REPORTS.CADENCES.BY_STATUS'),
        data_url: cadenceChartRef.value.chart.toBase64Image(),
      },
    ].filter(Boolean);

    const response = await WeeklyOpsReportsAPI.downloadPdf(
      filters.value.inboxId,
      report.value.id,
      chartImages
    );
    downloadBlobFile(
      `reporte-semanal-${report.value.inbox_id}-${report.value.period_start}.pdf`,
      response.data
    );
  } catch (error) {
    useAlert(t('WEEKLY_OPS_REPORTS.ERRORS.DOWNLOAD'));
  } finally {
    isDownloading.value = false;
  }
};

// Leads/deals de Zoho del periodo EXACTO de este reporte, uno por fila -- para auditar contra el
// CRM cuando el número mostrado se cuestiona (ver V2::Reports::RevenueIntelligenceLeadsExportBuilder,
// mismo builder/data mart que ya usa el dashboard de Revenue Intelligence).
const downloadLeadsExport = async () => {
  if (!report.value) return;

  isDownloadingLeadsExport.value = true;
  try {
    const response = await WeeklyOpsReportsAPI.downloadLeadsExport(
      filters.value.inboxId,
      report.value.id
    );
    downloadCsvFile(
      `leads-deals-${report.value.inbox_id}-${report.value.period_start}.csv`,
      response.data
    );
  } catch (error) {
    useAlert(t('WEEKLY_OPS_REPORTS.ERRORS.LEADS_EXPORT'));
  } finally {
    isDownloadingLeadsExport.value = false;
  }
};

// Sección "Auditoría" visible en pantalla -- tabla con los leads/deals del periodo exacto de este
// reporte, SIN salir de la página (a diferencia de downloadLeadsExport, que descarga el CSV
// completo). Se recarga sola cada vez que cambia el reporte mostrado (nuevo id), igual que las
// demás cards de KPIs -- no depende de una acción manual del usuario. Paginada en servidor (ver
// controller#leads_audit) -- auditPage dispara un refetch, no se trae todo de una vez.
const auditData = ref(null); // { total_count, page, per_page, total_pages, rows }
const isLoadingAudit = ref(false);
const auditPage = ref(1);

const fetchLeadsAudit = async () => {
  if (!report.value) return;

  isLoadingAudit.value = true;
  try {
    const response = await WeeklyOpsReportsAPI.getLeadsAudit(
      filters.value.inboxId,
      report.value.id,
      auditPage.value
    );
    auditData.value = response.data;
  } catch (error) {
    useAlert(t('WEEKLY_OPS_REPORTS.ERRORS.LEADS_AUDIT'));
  } finally {
    isLoadingAudit.value = false;
  }
};

const goToAuditPage = page => {
  auditPage.value = page;
  fetchLeadsAudit();
};

// Leads de este periodo sin NINGÚN seguimiento humano (ni llamada, ni WhatsApp, ni marcado
// "Contactado"/descartado en Zoho) -- mismo signal_type 'lead_no_contact' que ya mantiene
// RevenueIntelligence::DetectRisksJob, acotado a este inbox/periodo. Caso real que lo motivó:
// al reconciliar "Leads totales" del embudo contra el total de Zoho (Fuego, septiembre 2026),
// varios de los leads que solo aparecían en Zoho resultaron sin ninguna llamada ni WhatsApp.
// Paginada en servidor igual que auditData, con su propio auditPage/noContactPage independiente.
const noContactData = ref(null); // { total_count, page, per_page, total_pages, rows }
const isLoadingNoContact = ref(false);
const noContactPage = ref(1);

const fetchNoContactLeads = async () => {
  if (!report.value) return;

  isLoadingNoContact.value = true;
  try {
    const response = await WeeklyOpsReportsAPI.getNoContactLeads(
      filters.value.inboxId,
      report.value.id,
      noContactPage.value
    );
    noContactData.value = response.data;
  } catch (error) {
    useAlert(t('WEEKLY_OPS_REPORTS.ERRORS.NO_CONTACT_LEADS'));
  } finally {
    isLoadingNoContact.value = false;
  }
};

const goToNoContactPage = page => {
  noContactPage.value = page;
  fetchNoContactLeads();
};

watch(
  () => report.value?.id,
  id => {
    auditData.value = null;
    noContactData.value = null;
    auditPage.value = 1;
    noContactPage.value = 1;
    if (id) {
      fetchLeadsAudit();
      fetchNoContactLeads();
    }
  }
);

const auditRows = computed(() => auditData.value?.rows ?? []);
const auditTotalCount = computed(() => auditData.value?.total_count ?? 0);

const noContactRows = computed(() => noContactData.value?.rows ?? []);
const noContactTotalCount = computed(
  () => noContactData.value?.total_count ?? 0
);
</script>

<template>
  <div class="overflow-auto bg-n-surface-1 w-full px-6">
    <div class="max-w-6xl mx-auto pb-12">
      <ReportHeader
        :header-title="t('WEEKLY_OPS_REPORTS.HEADER')"
        :header-description="t('WEEKLY_OPS_REPORTS.DESCRIPTION')"
      >
        <Button
          size="sm"
          variant="outline"
          icon="i-lucide-download"
          :is-loading="isDownloading"
          :disabled="!report || report.status !== 'completed'"
          :label="t('WEEKLY_OPS_REPORTS.DOWNLOAD_PDF')"
          @click="downloadPdf"
        />
        <Button
          size="sm"
          variant="outline"
          icon="i-lucide-table"
          :is-loading="isDownloadingLeadsExport"
          :disabled="!report"
          :label="t('WEEKLY_OPS_REPORTS.LEADS_EXPORT')"
          @click="downloadLeadsExport"
        />
      </ReportHeader>

      <div class="flex flex-wrap items-end gap-3 mb-6">
        <div class="flex flex-col gap-1">
          <label class="text-xs text-n-slate-11">
            {{ t('WEEKLY_OPS_REPORTS.FILTERS.INBOX') }}
          </label>
          <select v-model="filters.inboxId" class="!mb-0 !h-8 text-sm">
            <option value="">
              {{ t('WEEKLY_OPS_REPORTS.FILTERS.SELECT_INBOX') }}
            </option>
            <option v-for="inbox in inboxes" :key="inbox.id" :value="inbox.id">
              {{ inbox.name }}
            </option>
          </select>
        </div>
        <div class="flex flex-col gap-1">
          <label class="text-xs text-n-slate-11">
            {{ t('WEEKLY_OPS_REPORTS.FILTERS.PERIOD_TYPE') }}
          </label>
          <select v-model="filters.periodType" class="!mb-0 !h-8 text-sm">
            <option value="week">
              {{ t('WEEKLY_OPS_REPORTS.FILTERS.WEEK') }}
            </option>
            <option value="month">
              {{ t('WEEKLY_OPS_REPORTS.FILTERS.MONTH') }}
            </option>
            <option value="quarter">
              {{ t('WEEKLY_OPS_REPORTS.FILTERS.QUARTER') }}
            </option>
          </select>
        </div>

        <template v-if="filters.periodType === 'week'">
          <div class="flex flex-col gap-1">
            <label class="text-xs text-n-slate-11">
              {{ t('WEEKLY_OPS_REPORTS.FILTERS.SINCE') }}
            </label>
            <input
              v-model="filters.since"
              type="date"
              class="!mb-0 !h-8 text-sm"
            />
          </div>
          <div class="flex flex-col gap-1">
            <label class="text-xs text-n-slate-11">
              {{ t('WEEKLY_OPS_REPORTS.FILTERS.UNTIL') }}
            </label>
            <input
              v-model="filters.until"
              type="date"
              class="!mb-0 !h-8 text-sm"
            />
          </div>
        </template>

        <div
          v-else-if="filters.periodType === 'month'"
          class="flex flex-col gap-1"
        >
          <label class="text-xs text-n-slate-11">
            {{ t('WEEKLY_OPS_REPORTS.FILTERS.MONTH') }}
          </label>
          <input v-model="monthValue" type="month" class="!mb-0 !h-8 text-sm" />
        </div>

        <template v-else>
          <div class="flex flex-col gap-1">
            <label class="text-xs text-n-slate-11">
              {{ t('WEEKLY_OPS_REPORTS.FILTERS.QUARTER') }}
            </label>
            <select v-model.number="quarterNumber" class="!mb-0 !h-8 text-sm">
              <option :value="1">
                {{ t('WEEKLY_OPS_REPORTS.FILTERS.Q1') }}
              </option>
              <option :value="2">
                {{ t('WEEKLY_OPS_REPORTS.FILTERS.Q2') }}
              </option>
              <option :value="3">
                {{ t('WEEKLY_OPS_REPORTS.FILTERS.Q3') }}
              </option>
              <option :value="4">
                {{ t('WEEKLY_OPS_REPORTS.FILTERS.Q4') }}
              </option>
            </select>
          </div>
          <div class="flex flex-col gap-1">
            <label class="text-xs text-n-slate-11">&nbsp;</label>
            <input
              v-model.number="quarterYear"
              type="number"
              class="!mb-0 !h-8 text-sm w-24"
            />
          </div>
        </template>

        <Button
          size="sm"
          icon="i-lucide-sparkles"
          :is-loading="isLoading"
          :disabled="!canGenerate"
          :label="t('WEEKLY_OPS_REPORTS.GENERATE')"
          @click="fetchOrGenerate"
        />
      </div>

      <ReportBrandingPanel v-if="filters.inboxId" :inbox-id="filters.inboxId" />

      <div v-if="isLoading" class="flex flex-col items-center gap-3 py-8">
        <Spinner />
        <p
          v-if="report?.status === 'pending'"
          class="text-sm text-n-slate-11 m-0"
        >
          {{ t('WEEKLY_OPS_REPORTS.GENERATING') }}
        </p>
      </div>

      <div
        v-else-if="!report || report.status !== 'completed'"
        class="text-sm text-n-slate-11 py-8 text-center rounded-xl shadow outline-1 outline outline-n-container bg-n-solid-2 mb-6"
      >
        {{
          report?.status === 'failed'
            ? t('WEEKLY_OPS_REPORTS.ERRORS.FAILED')
            : t('WEEKLY_OPS_REPORTS.EMPTY')
        }}
      </div>

      <template v-else>
        <div
          class="grid grid-cols-2 md:grid-cols-4 gap-4 mb-6 p-5 rounded-xl shadow outline-1 outline outline-n-container bg-n-solid-2"
        >
          <ReportMetricCard
            :label="t('WEEKLY_OPS_REPORTS.CONTACT_TIME.FIRST_RESPONSE')"
            :value="`${kpis.contact_time.first_response ?? '—'} min`"
            :info-text="
              t('WEEKLY_OPS_REPORTS.CONTACT_TIME.FIRST_RESPONSE_INFO')
            "
          />
          <ReportMetricCard
            :label="t('WEEKLY_OPS_REPORTS.CONTACT_TIME.REPLY_TIME')"
            :value="`${kpis.contact_time.reply_time ?? '—'} min`"
            :info-text="t('WEEKLY_OPS_REPORTS.CONTACT_TIME.REPLY_TIME_INFO')"
          />
          <ReportMetricCard
            :label="t('WEEKLY_OPS_REPORTS.VOLUME.NEW_CONVERSATIONS')"
            :value="String(kpis.volume.new_conversations)"
            :info-text="t('WEEKLY_OPS_REPORTS.VOLUME.NEW_CONVERSATIONS_INFO')"
          />
          <ReportMetricCard
            :label="t('WEEKLY_OPS_REPORTS.CADENCES.RESPONSE_RATE')"
            :value="`${kpis.cadences.response_rate ?? 0}%`"
            :info-text="t('WEEKLY_OPS_REPORTS.CADENCES.RESPONSE_RATE_INFO')"
          />
          <template v-if="kpis.deals_created">
            <ReportMetricCard
              :label="t('WEEKLY_OPS_REPORTS.DEALS.TOTAL')"
              :value="String(kpis.deals_created.total)"
              :info-text="t('WEEKLY_OPS_REPORTS.DEALS.TOTAL_INFO')"
            />
            <ReportMetricCard
              :label="t('WEEKLY_OPS_REPORTS.DEALS.CONVERSION_RATE')"
              :value="`${kpis.deals_created.conversion_rate}%`"
              :info-text="t('WEEKLY_OPS_REPORTS.DEALS.CONVERSION_RATE_INFO')"
            />
          </template>
        </div>

        <div
          v-if="kpis.deals_activity"
          class="mb-6 p-5 rounded-xl shadow outline-1 outline outline-n-container bg-n-solid-2"
        >
          <h3 class="text-base font-semibold text-n-slate-12 mb-3">
            {{ t('WEEKLY_OPS_REPORTS.DEALS_ACTIVITY.TITLE') }}
          </h3>
          <CardAnalysisNote :text="report.card_analyses?.deals_activity" />
          <div class="grid grid-cols-3 gap-4">
            <ReportMetricCard
              :label="t('WEEKLY_OPS_REPORTS.DEALS_ACTIVITY.TOTAL')"
              :value="String(kpis.deals_activity.total)"
              :info-text="t('WEEKLY_OPS_REPORTS.DEALS_ACTIVITY.TOTAL_INFO')"
            />
            <ReportMetricCard
              :label="t('WEEKLY_OPS_REPORTS.DEALS_ACTIVITY.VISITA_EFECTIVA')"
              :value="String(kpis.deals_activity.visita_efectiva)"
              :info-text="
                t('WEEKLY_OPS_REPORTS.DEALS_ACTIVITY.VISITA_EFECTIVA_INFO')
              "
            />
            <ReportMetricCard
              :label="t('WEEKLY_OPS_REPORTS.DEALS_ACTIVITY.CLOSED_WON')"
              :value="String(kpis.deals_activity.closed_won)"
              :info-text="
                t('WEEKLY_OPS_REPORTS.DEALS_ACTIVITY.CLOSED_WON_INFO')
              "
            />
          </div>
        </div>

        <div
          v-if="report.llm_analysis"
          class="mb-6 p-5 rounded-xl shadow outline-1 outline outline-n-container bg-n-solid-2"
        >
          <h3 class="text-base font-semibold text-n-slate-12 mb-3">
            {{ t('WEEKLY_OPS_REPORTS.ANALYSIS.TITLE') }}
          </h3>
          <p class="text-sm text-n-slate-11 whitespace-pre-line m-0">
            {{ report.llm_analysis }}
          </p>
        </div>

        <div
          v-if="
            kpis.zoho_leads_timeline && kpis.zoho_leads_timeline.labels.length
          "
          class="mb-6 p-5 rounded-xl shadow outline-1 outline outline-n-container bg-n-solid-2"
        >
          <h3 class="text-base font-semibold text-n-slate-12 mb-3">
            {{ leadsTimelineTitle }}
          </h3>
          <CardAnalysisNote :text="report.card_analyses?.leads_timeline" />
          <div class="h-64">
            <LineChart
              ref="leadsTimelineChartRef"
              :collection="leadsTimelineChartData"
            />
          </div>
        </div>

        <div
          v-if="kpis.pipeline"
          class="flex flex-col gap-5 mb-6 p-5 rounded-xl shadow outline-1 outline outline-n-container bg-n-solid-2"
        >
          <h3 class="text-base font-semibold text-n-slate-12 m-0">
            {{ t('WEEKLY_OPS_REPORTS.PIPELINE.TITLE') }}
          </h3>
          <CardAnalysisNote :text="report.card_analyses?.pipeline" />
          <FunnelStageMeter
            v-for="stage in kpis.pipeline.stages"
            :key="stage.stage"
            :icon="STAGE_ICONS[stage.stage]"
            :label="
              t(
                `REVENUE_INTELLIGENCE_REPORTS.EVENT_TYPES.${stage.stage.toUpperCase()}`
              )
            "
            :count="stage.count"
            :actual-percent="stage.actual_percent"
            :target-percent="stage.target_percent"
            :delta="stage.delta"
            :taper-percent="STAGE_TAPER[stage.stage]"
            :activity-count="stage.seguimiento_count"
            :activity-tooltip="
              t('REVENUE_INTELLIGENCE_REPORTS.FUNNEL.SEGUIMIENTO_TOOLTIP')
            "
            :lost-count="stage.lost_count"
            :lost-tooltip="
              t('REVENUE_INTELLIGENCE_REPORTS.FUNNEL.LOST_TOOLTIP')
            "
          />
        </div>

        <div
          v-if="kpis.zoho_leads"
          class="mb-6 p-5 rounded-xl shadow outline-1 outline outline-n-container bg-n-solid-2 overflow-x-auto"
        >
          <h3 class="text-base font-semibold text-n-slate-12 mb-3">
            {{ t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.PIPELINE_STATUS_TITLE') }}
          </h3>
          <CardAnalysisNote
            :text="report.card_analyses?.zoho_pipeline_status"
          />

          <h4 class="text-sm font-semibold text-n-slate-12 mb-2">
            {{
              t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.PIPELINE_STATUS_NEW_TITLE', {
                count: kpis.zoho_leads.new_count,
              })
            }}
          </h4>
          <table class="w-full text-sm mb-5">
            <thead>
              <tr class="text-left text-n-slate-11">
                <th class="py-1 pr-3 font-medium">
                  {{ t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.STATUS') }}
                </th>
                <th class="py-1 pr-3 font-medium">
                  {{ t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.LEADS') }}
                </th>
                <th class="py-1 font-medium">%</th>
              </tr>
            </thead>
            <tbody>
              <tr
                v-for="(count, status) in kpis.zoho_leads.by_status_new"
                :key="status"
                class="border-t border-n-container text-n-slate-12"
              >
                <td class="py-1.5 pr-3">{{ status }}</td>
                <td class="py-1.5 pr-3">{{ count }}</td>
                <td class="py-1.5">
                  {{ percentOf(count, kpis.zoho_leads.new_count) }}
                </td>
              </tr>
            </tbody>
          </table>

          <h4 class="text-sm font-semibold text-n-slate-12 mb-2">
            {{
              t(
                'WEEKLY_OPS_REPORTS.ZOHO_LEADS.PIPELINE_STATUS_FOLLOW_UP_TITLE',
                {
                  count: kpis.zoho_leads.follow_up_count,
                }
              )
            }}
          </h4>
          <table class="w-full text-sm">
            <thead>
              <tr class="text-left text-n-slate-11">
                <th class="py-1 pr-3 font-medium">
                  {{ t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.STATUS') }}
                </th>
                <th class="py-1 pr-3 font-medium">
                  {{ t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.LEADS') }}
                </th>
                <th class="py-1 font-medium">%</th>
              </tr>
            </thead>
            <tbody>
              <tr
                v-for="(count, status) in kpis.zoho_leads.by_status_follow_up"
                :key="status"
                class="border-t border-n-container text-n-slate-12"
              >
                <td class="py-1.5 pr-3">{{ status }}</td>
                <td class="py-1.5 pr-3">{{ count }}</td>
                <td class="py-1.5">
                  {{ percentOf(count, kpis.zoho_leads.follow_up_count) }}
                </td>
              </tr>
            </tbody>
          </table>
        </div>

        <div
          class="mb-6 p-5 rounded-xl shadow outline-1 outline outline-n-container bg-n-solid-2"
        >
          <h3 class="text-base font-semibold text-n-slate-12 mb-3">
            {{ t('WEEKLY_OPS_REPORTS.CONTACT_TIME.TITLE') }}
          </h3>
          <CardAnalysisNote :text="report.card_analyses?.contact_time" />
          <div class="h-64">
            <BarChart
              ref="contactTimeChartRef"
              :collection="contactTimeChartData"
            />
          </div>
        </div>

        <div
          v-if="kpis.contact_time_by_period_of_week"
          class="mb-6 p-5 rounded-xl shadow outline-1 outline outline-n-container bg-n-solid-2 overflow-x-auto"
        >
          <h3 class="text-base font-semibold text-n-slate-12 mb-3">
            {{ t('WEEKLY_OPS_REPORTS.PERIOD_OF_WEEK.TITLE') }}
          </h3>
          <CardAnalysisNote
            :text="report.card_analyses?.contact_time_by_period"
          />
          <table class="w-full text-sm">
            <thead>
              <tr class="text-left text-n-slate-11">
                <th class="py-1 pr-3 font-medium">
                  {{ t('WEEKLY_OPS_REPORTS.PERIOD_OF_WEEK.PERIOD') }}
                </th>
                <th class="py-1 pr-3 font-medium">
                  {{ t('WEEKLY_OPS_REPORTS.CONTACT_TIME.FIRST_RESPONSE') }}
                </th>
                <th class="py-1 font-medium">
                  {{ t('WEEKLY_OPS_REPORTS.CONTACT_TIME.REPLY_TIME') }}
                </th>
              </tr>
            </thead>
            <tbody>
              <tr class="border-t border-n-container text-n-slate-12">
                <td class="py-1.5 pr-3">
                  {{ t('WEEKLY_OPS_REPORTS.PERIOD_OF_WEEK.WEEKDAY') }}
                </td>
                <td class="py-1.5 pr-3">
                  {{
                    `${kpis.contact_time_by_period_of_week.weekday?.first_response ?? '—'} min`
                  }}
                </td>
                <td class="py-1.5">
                  {{
                    `${kpis.contact_time_by_period_of_week.weekday?.reply_time ?? '—'} min`
                  }}
                </td>
              </tr>
              <tr class="border-t border-n-container text-n-slate-12">
                <td class="py-1.5 pr-3">
                  {{ t('WEEKLY_OPS_REPORTS.PERIOD_OF_WEEK.WEEKEND') }}
                </td>
                <td class="py-1.5 pr-3">
                  {{
                    `${kpis.contact_time_by_period_of_week.weekend?.first_response ?? '—'} min`
                  }}
                </td>
                <td class="py-1.5">
                  {{
                    `${kpis.contact_time_by_period_of_week.weekend?.reply_time ?? '—'} min`
                  }}
                </td>
              </tr>
            </tbody>
          </table>

          <template
            v-if="
              kpis.by_advisor &&
              kpis.by_advisor.some(advisor => advisor.by_period_of_week)
            "
          >
            <h4 class="text-sm font-semibold text-n-slate-12 mt-5 mb-2">
              {{ t('WEEKLY_OPS_REPORTS.PERIOD_OF_WEEK.BY_ADVISOR_TITLE') }}
            </h4>
            <table class="w-full text-sm">
              <thead>
                <tr class="text-left text-n-slate-11">
                  <th class="py-1 pr-3 font-medium">
                    {{ t('WEEKLY_OPS_REPORTS.BY_ADVISOR.ADVISOR') }}
                  </th>
                  <th class="py-1 pr-3 font-medium">
                    {{ t('WEEKLY_OPS_REPORTS.PERIOD_OF_WEEK.WEEKDAY') }}
                  </th>
                  <th class="py-1 pr-3 font-medium">
                    {{ t('WEEKLY_OPS_REPORTS.PERIOD_OF_WEEK.WEEKEND') }}
                  </th>
                  <th class="py-1 font-medium">
                    {{
                      t(
                        'WEEKLY_OPS_REPORTS.PERIOD_OF_WEEK.CONVERSATIONS_BY_PERIOD'
                      )
                    }}
                  </th>
                </tr>
              </thead>
              <tbody>
                <tr
                  v-for="advisor in kpis.by_advisor"
                  :key="advisor.user_id"
                  class="border-t border-n-container text-n-slate-12"
                >
                  <td class="py-1.5 pr-3">{{ advisor.name }}</td>
                  <td class="py-1.5 pr-3">
                    {{
                      `${advisor.by_period_of_week?.weekday?.contact_time?.first_response ?? '—'} min`
                    }}
                  </td>
                  <td class="py-1.5 pr-3">
                    {{
                      `${advisor.by_period_of_week?.weekend?.contact_time?.first_response ?? '—'} min`
                    }}
                  </td>
                  <td class="py-1.5">
                    {{
                      `${advisor.by_period_of_week?.weekday?.conversations_count ?? 0} / ${advisor.by_period_of_week?.weekend?.conversations_count ?? 0}`
                    }}
                  </td>
                </tr>
              </tbody>
            </table>
          </template>
        </div>

        <div
          v-if="kpis.by_advisor && kpis.by_advisor.length"
          class="mb-6 p-5 rounded-xl shadow outline-1 outline outline-n-container bg-n-solid-2 overflow-x-auto"
        >
          <h3 class="text-base font-semibold text-n-slate-12 mb-3">
            {{ t('WEEKLY_OPS_REPORTS.BY_ADVISOR.TITLE') }}
          </h3>
          <CardAnalysisNote :text="report.card_analyses?.by_advisor" />
          <table class="w-full text-sm">
            <thead>
              <tr class="text-left text-n-slate-11">
                <th class="py-1 pr-3 font-medium">
                  {{ t('WEEKLY_OPS_REPORTS.BY_ADVISOR.ADVISOR') }}
                </th>
                <th class="py-1 pr-3 font-medium">
                  {{ t('WEEKLY_OPS_REPORTS.BY_ADVISOR.CONVERSATIONS') }}
                </th>
                <th class="py-1 pr-3 font-medium">
                  {{ t('WEEKLY_OPS_REPORTS.CONTACT_TIME.FIRST_RESPONSE') }}
                </th>
                <th class="py-1 font-medium">
                  {{ t('WEEKLY_OPS_REPORTS.CONTACT_TIME.REPLY_TIME') }}
                </th>
              </tr>
            </thead>
            <tbody>
              <tr
                v-for="advisor in kpis.by_advisor"
                :key="advisor.user_id"
                class="border-t border-n-container text-n-slate-12"
              >
                <td class="py-1.5 pr-3">{{ advisor.name }}</td>
                <td class="py-1.5 pr-3">{{ advisor.conversations_count }}</td>
                <td class="py-1.5 pr-3">
                  {{ `${advisor.contact_time.first_response ?? '—'} min` }}
                </td>
                <td class="py-1.5">
                  {{ `${advisor.contact_time.reply_time ?? '—'} min` }}
                </td>
              </tr>
            </tbody>
          </table>
        </div>

        <div
          v-if="conversionTotalsChartData.labels.length"
          class="mb-6 p-5 rounded-xl shadow outline-1 outline outline-n-container bg-n-solid-2"
        >
          <h3 class="text-base font-semibold text-n-slate-12 mb-3">
            {{ t('WEEKLY_OPS_REPORTS.CONVERSION_BY_OWNER.TITLE') }}
          </h3>
          <CardAnalysisNote :text="report.card_analyses?.conversion_totals" />
          <p class="text-xs text-n-slate-11 mb-4">
            {{ t('WEEKLY_OPS_REPORTS.CONVERSION_BY_OWNER.HINT') }}
          </p>
          <div class="h-64">
            <BarChart
              ref="conversionTotalsChartRef"
              :collection="conversionTotalsChartData"
            />
          </div>
        </div>

        <div
          v-if="kpis.zoho_leads"
          class="mb-6 p-5 rounded-xl shadow outline-1 outline outline-n-container bg-n-solid-2 overflow-x-auto"
        >
          <h3 class="text-base font-semibold text-n-slate-12 mb-3">
            {{ t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.SOURCE_TITLE') }}
          </h3>
          <CardAnalysisNote :text="report.card_analyses?.zoho_source" />
          <table class="w-full text-sm">
            <thead>
              <tr class="text-left text-n-slate-11">
                <th class="py-1 pr-3 font-medium">
                  {{ t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.SOURCE') }}
                </th>
                <th class="py-1 pr-3 font-medium">
                  {{ t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.LEADS') }}
                </th>
                <th class="py-1 font-medium">%</th>
              </tr>
            </thead>
            <tbody>
              <tr
                v-for="(count, source) in kpis.zoho_leads.by_source"
                :key="source"
                class="border-t border-n-container text-n-slate-12"
              >
                <td class="py-1.5 pr-3">{{ source }}</td>
                <td class="py-1.5 pr-3">{{ count }}</td>
                <td class="py-1.5">
                  {{ percentOf(count, kpis.zoho_leads.total) }}
                </td>
              </tr>
            </tbody>
          </table>
          <p class="text-sm text-n-slate-11 mt-3 mb-0">
            {{
              t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.QUALITY_LEADS', {
                count: kpis.zoho_leads.quality_leads_count,
                percent: kpis.zoho_leads.quality_leads_percent,
              })
            }}
          </p>
        </div>

        <div
          v-if="qualityBySourceChartData.labels.length"
          class="mb-6 p-5 rounded-xl shadow outline-1 outline outline-n-container bg-n-solid-2"
        >
          <h3 class="text-base font-semibold text-n-slate-12 mb-3">
            {{ t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.QUALITY_BY_SOURCE_TITLE') }}
          </h3>
          <CardAnalysisNote :text="report.card_analyses?.quality_by_source" />
          <div class="h-64">
            <BarChart
              ref="qualityBySourceChartRef"
              :collection="qualityBySourceChartData"
            />
          </div>
        </div>

        <div
          v-if="channelComparisonChartData.labels.length"
          class="mb-6 p-5 rounded-xl shadow outline-1 outline outline-n-container bg-n-solid-2"
        >
          <h3 class="text-base font-semibold text-n-slate-12 mb-3">
            {{ t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.CHANNEL_COMPARISON_TITLE') }}
          </h3>
          <CardAnalysisNote :text="report.card_analyses?.channel_comparison" />
          <div class="h-64">
            <BarChart
              ref="channelComparisonChartRef"
              :collection="channelComparisonChartData"
            />
          </div>
        </div>

        <div
          v-if="
            kpis.zoho_leads &&
            kpis.zoho_leads.by_owner &&
            Object.keys(kpis.zoho_leads.by_owner).length
          "
          class="mb-6 p-5 rounded-xl shadow outline-1 outline outline-n-container bg-n-solid-2 overflow-x-auto"
        >
          <h3 class="text-base font-semibold text-n-slate-12 mb-3">
            {{ t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.OWNER_TITLE') }}
          </h3>
          <p class="text-xs text-n-slate-11 mb-3">
            {{ t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.OWNER_HINT') }}
          </p>
          <CardAnalysisNote :text="report.card_analyses?.zoho_owner" />
          <table class="w-full text-sm">
            <thead>
              <tr class="text-left text-n-slate-11">
                <th class="py-1 pr-3 font-medium">
                  {{ t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.OWNER') }}
                </th>
                <th class="py-1 pr-3 font-medium">
                  {{ t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.OWNER_NEW') }}
                </th>
                <th class="py-1 pr-3 font-medium">%</th>
                <th class="py-1 font-medium">
                  {{ t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.OWNER_TOUCHED') }}
                </th>
              </tr>
            </thead>
            <tbody>
              <tr
                v-for="row in ownerDistributionRows"
                :key="row.owner"
                class="border-t border-n-container text-n-slate-12"
              >
                <td class="py-1.5 pr-3">{{ row.owner }}</td>
                <td class="py-1.5 pr-3">
                  {{ row.newCount === null ? '—' : row.newCount }}
                </td>
                <td class="py-1.5 pr-3">
                  {{
                    row.newCount === null
                      ? '—'
                      : percentOf(row.newCount, kpis.zoho_leads.new_count)
                  }}
                </td>
                <td class="py-1.5">{{ row.touchedCount }}</td>
              </tr>
            </tbody>
          </table>
        </div>

        <div
          v-if="discardReasonsTotal"
          class="mb-6 p-5 rounded-xl shadow outline-1 outline outline-n-container bg-n-solid-2 overflow-x-auto"
        >
          <h3 class="text-base font-semibold text-n-slate-12 mb-3">
            {{ t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.DISCARD_TITLE') }}
          </h3>
          <CardAnalysisNote :text="report.card_analyses?.discard_reasons" />
          <p
            v-if="discardSections.length > 1"
            class="text-xs text-n-slate-11 mb-4"
          >
            {{ t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.DISCARD_HINT') }}
          </p>
          <template v-for="section in discardSections" :key="section.key">
            <h4
              v-if="section.title"
              class="text-sm font-semibold text-n-slate-12 mb-2"
            >
              {{ section.title }}
            </h4>
            <p
              v-if="!Object.keys(section.reasons).length"
              class="text-sm text-n-slate-11 mb-5"
            >
              {{ t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.DISCARD_EMPTY') }}
            </p>
            <table v-else class="w-full text-sm mb-5 last:mb-0">
              <thead>
                <tr class="text-left text-n-slate-11">
                  <th class="py-1 pr-3 font-medium">
                    {{ t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.REASON') }}
                  </th>
                  <th class="py-1 pr-3 font-medium">
                    {{ t('WEEKLY_OPS_REPORTS.ZOHO_LEADS.LEADS') }}
                  </th>
                  <th class="py-1 font-medium">%</th>
                </tr>
              </thead>
              <tbody>
                <tr
                  v-for="(count, reason) in section.reasons"
                  :key="reason"
                  class="border-t border-n-container text-n-slate-12"
                >
                  <td class="py-1.5 pr-3">{{ reason }}</td>
                  <td class="py-1.5 pr-3">{{ count }}</td>
                  <td class="py-1.5">
                    {{ percentOf(count, section.total) }}
                  </td>
                </tr>
              </tbody>
            </table>
          </template>
        </div>

        <div
          v-if="kpis.schedule_distribution"
          class="mb-6 p-5 rounded-xl shadow outline-1 outline outline-n-container bg-n-solid-2"
        >
          <h3 class="text-base font-semibold text-n-slate-12 mb-3">
            {{ t('WEEKLY_OPS_REPORTS.SCHEDULE_DISTRIBUTION.TITLE') }}
          </h3>
          <CardAnalysisNote
            :text="report.card_analyses?.schedule_distribution"
          />
          <div class="grid grid-cols-2 gap-4">
            <ReportMetricCard
              :label="t('WEEKLY_OPS_REPORTS.SCHEDULE_DISTRIBUTION.WITHIN')"
              :value="String(kpis.schedule_distribution.within_business_hours)"
              :info-text="t('WEEKLY_OPS_REPORTS.SCHEDULE_DISTRIBUTION.WITHIN')"
            />
            <ReportMetricCard
              :label="t('WEEKLY_OPS_REPORTS.SCHEDULE_DISTRIBUTION.OUTSIDE')"
              :value="String(kpis.schedule_distribution.outside_business_hours)"
              :info-text="t('WEEKLY_OPS_REPORTS.SCHEDULE_DISTRIBUTION.OUTSIDE')"
            />
          </div>
        </div>

        <div
          v-if="kpis.aircall_calls"
          class="mb-6 p-5 rounded-xl shadow outline-1 outline outline-n-container bg-n-solid-2 overflow-x-auto"
        >
          <h3 class="text-base font-semibold text-n-slate-12 mb-3">
            {{ t('WEEKLY_OPS_REPORTS.CALLS.TITLE') }}
          </h3>
          <CardAnalysisNote :text="report.card_analyses?.aircall_calls" />
          <div class="grid grid-cols-2 md:grid-cols-4 gap-4 mb-5">
            <ReportMetricCard
              :label="t('WEEKLY_OPS_REPORTS.CALLS.TOTAL')"
              :value="String(kpis.aircall_calls.total)"
              :info-text="t('WEEKLY_OPS_REPORTS.CALLS.TOTAL_INFO')"
            />
            <ReportMetricCard
              :label="t('WEEKLY_OPS_REPORTS.CALLS.ANSWERED_PERCENT')"
              :value="`${kpis.aircall_calls.answered_percent}%`"
              :info-text="t('WEEKLY_OPS_REPORTS.CALLS.ANSWERED_PERCENT_INFO')"
            />
            <ReportMetricCard
              :label="t('WEEKLY_OPS_REPORTS.CALLS.AVG_DURATION')"
              :value="formatDuration(kpis.aircall_calls.avg_duration_seconds)"
              :info-text="t('WEEKLY_OPS_REPORTS.CALLS.AVG_DURATION_INFO')"
            />
            <ReportMetricCard
              :label="t('WEEKLY_OPS_REPORTS.CALLS.DIRECTION')"
              :value="`${kpis.aircall_calls.incoming} / ${kpis.aircall_calls.outgoing}`"
              :info-text="t('WEEKLY_OPS_REPORTS.CALLS.DIRECTION_INFO')"
            />
          </div>

          <div
            v-if="kpis.aircall_calls.voicemail"
            class="grid grid-cols-2 md:grid-cols-4 gap-4 mb-5"
          >
            <ReportMetricCard
              :label="t('WEEKLY_OPS_REPORTS.CALLS.VOICEMAIL_PERCENT')"
              :value="`${kpis.aircall_calls.voicemail.percent_of_answered}%`"
              :info-text="t('WEEKLY_OPS_REPORTS.CALLS.VOICEMAIL_PERCENT_INFO')"
            />
            <ReportMetricCard
              :label="t('WEEKLY_OPS_REPORTS.CALLS.VOICEMAIL_RECOVERED_PERCENT')"
              :value="`${kpis.aircall_calls.voicemail.recovered_percent}%`"
              :info-text="
                t('WEEKLY_OPS_REPORTS.CALLS.VOICEMAIL_RECOVERED_PERCENT_INFO')
              "
              :disabled="kpis.aircall_calls.voicemail.count === 0"
            />
            <ReportMetricCard
              :label="t('WEEKLY_OPS_REPORTS.CALLS.VOICEMAIL_RECOVERY_TIME')"
              :value="
                formatRecoveryHours(
                  kpis.aircall_calls.voicemail.avg_recovery_hours
                )
              "
              :info-text="
                t('WEEKLY_OPS_REPORTS.CALLS.VOICEMAIL_RECOVERY_TIME_INFO')
              "
              :disabled="kpis.aircall_calls.voicemail.recovered_count === 0"
            />
            <ReportMetricCard
              v-if="kpis.aircall_calls.voicemail.not_yet_analyzed"
              :label="t('WEEKLY_OPS_REPORTS.CALLS.VOICEMAIL_NOT_YET_ANALYZED')"
              :value="String(kpis.aircall_calls.voicemail.not_yet_analyzed)"
              :info-text="
                t('WEEKLY_OPS_REPORTS.CALLS.VOICEMAIL_NOT_YET_ANALYZED_INFO')
              "
            />
          </div>

          <template v-if="kpis.aircall_calls.by_advisor.length">
            <h4 class="text-sm font-semibold text-n-slate-12 mb-2">
              {{ t('WEEKLY_OPS_REPORTS.CALLS.BY_ADVISOR_TITLE') }}
            </h4>
            <table class="w-full text-sm">
              <thead>
                <tr class="text-left text-n-slate-11">
                  <th class="py-1 pr-3 font-medium">
                    {{ t('WEEKLY_OPS_REPORTS.CALLS.ADVISOR') }}
                  </th>
                  <th class="py-1 pr-3 font-medium">
                    {{ t('WEEKLY_OPS_REPORTS.CALLS.TOTAL_CALLS') }}
                  </th>
                  <th class="py-1 pr-3 font-medium">
                    {{ t('WEEKLY_OPS_REPORTS.CALLS.ANSWERED_PERCENT') }}
                  </th>
                  <th class="py-1 font-medium">
                    {{ t('WEEKLY_OPS_REPORTS.CALLS.AVG_DURATION_SHORT') }}
                  </th>
                </tr>
              </thead>
              <tbody>
                <tr
                  v-for="advisor in kpis.aircall_calls.by_advisor"
                  :key="advisor.user_id"
                  class="border-t border-n-container text-n-slate-12"
                >
                  <td class="py-1.5 pr-3">{{ advisor.name }}</td>
                  <td class="py-1.5 pr-3">{{ advisor.total }}</td>
                  <td class="py-1.5 pr-3">{{ advisor.answered_percent }}%</td>
                  <td class="py-1.5">
                    {{ formatDuration(advisor.avg_duration_seconds) }}
                  </td>
                </tr>
              </tbody>
            </table>
          </template>
        </div>

        <div
          v-if="
            kpis.cadences.by_status &&
            Object.keys(kpis.cadences.by_status).length
          "
          class="mb-6 p-5 rounded-xl shadow outline-1 outline outline-n-container bg-n-solid-2"
        >
          <h3 class="text-base font-semibold text-n-slate-12 mb-3">
            {{ t('WEEKLY_OPS_REPORTS.CADENCES.BY_STATUS') }}
          </h3>
          <CardAnalysisNote :text="report.card_analyses?.cadences" />
          <div class="h-64">
            <BarChart ref="cadenceChartRef" :collection="cadenceChartData" />
          </div>
        </div>

        <div
          class="mb-6 p-5 rounded-xl shadow outline-1 outline outline-n-container bg-n-solid-2 overflow-x-auto"
        >
          <div class="flex items-center justify-between mb-1">
            <h3 class="text-base font-semibold text-n-slate-12 mt-0">
              {{ t('WEEKLY_OPS_REPORTS.AUDIT.TITLE') }}
            </h3>
            <Button
              size="sm"
              variant="outline"
              icon="i-lucide-download"
              :is-loading="isDownloadingLeadsExport"
              :label="t('WEEKLY_OPS_REPORTS.LEADS_EXPORT')"
              @click="downloadLeadsExport"
            />
          </div>
          <p class="text-sm text-n-slate-11 mb-4">
            {{ t('WEEKLY_OPS_REPORTS.AUDIT.DESCRIPTION') }}
          </p>

          <div v-if="isLoadingAudit" class="flex justify-center py-8">
            <Spinner />
          </div>
          <template v-else>
            <div
              v-if="!auditRows.length"
              class="text-sm text-n-slate-11 py-4 text-center"
            >
              {{ t('WEEKLY_OPS_REPORTS.AUDIT.EMPTY') }}
            </div>
            <table v-else class="woot-table w-full text-sm">
              <thead>
                <tr class="text-left text-n-slate-11">
                  <th class="py-1 pr-3 font-medium">
                    {{ t('WEEKLY_OPS_REPORTS.AUDIT.TABLE.ZOHO_ID') }}
                  </th>
                  <th class="py-1 pr-3 font-medium">
                    {{ t('WEEKLY_OPS_REPORTS.AUDIT.TABLE.NAME') }}
                  </th>
                  <th class="py-1 pr-3 font-medium">
                    {{ t('WEEKLY_OPS_REPORTS.AUDIT.TABLE.CREATED_AT') }}
                  </th>
                  <th class="py-1 pr-3 font-medium">
                    {{ t('WEEKLY_OPS_REPORTS.AUDIT.TABLE.SOURCE') }}
                  </th>
                  <th class="py-1 pr-3 font-medium">
                    {{ t('WEEKLY_OPS_REPORTS.AUDIT.TABLE.STATUS') }}
                  </th>
                  <th class="py-1 pr-3 font-medium">
                    {{ t('WEEKLY_OPS_REPORTS.AUDIT.TABLE.DISCARDED') }}
                  </th>
                  <th class="py-1 pr-3 font-medium">
                    {{ t('WEEKLY_OPS_REPORTS.AUDIT.TABLE.IS_DEAL') }}
                  </th>
                  <th class="py-1 font-medium">
                    {{ t('WEEKLY_OPS_REPORTS.AUDIT.TABLE.DEAL_STAGE') }}
                  </th>
                </tr>
              </thead>
              <tbody>
                <tr
                  v-for="row in auditRows"
                  :key="row.zoho_lead_id"
                  class="border-t border-n-container text-n-slate-12"
                >
                  <td class="py-1.5 pr-3">{{ row.zoho_lead_id }}</td>
                  <td class="py-1.5 pr-3">{{ row.nombre || '—' }}</td>
                  <td class="py-1.5 pr-3">{{ row.fecha_creacion || '—' }}</td>
                  <td class="py-1.5 pr-3">{{ row.lead_source || '—' }}</td>
                  <td class="py-1.5 pr-3">{{ row.estado || '—' }}</td>
                  <td class="py-1.5 pr-3">
                    {{ row.descartado }}
                    {{ row.razon_descarte ? `(${row.razon_descarte})` : '' }}
                  </td>
                  <td class="py-1.5 pr-3">{{ row.es_deal }}</td>
                  <td class="py-1.5">{{ row.etapa_deal || '—' }}</td>
                </tr>
              </tbody>
            </table>
            <PaginationFooter
              v-if="auditRows.length"
              class="mt-2 !px-0"
              :current-page="auditPage"
              :total-items="auditTotalCount"
              :items-per-page="auditData?.per_page || 25"
              @update:current-page="goToAuditPage"
            />
          </template>
        </div>

        <div
          class="mb-6 p-5 rounded-xl shadow outline-1 outline outline-n-container bg-n-solid-2 overflow-x-auto"
        >
          <h3 class="text-base font-semibold text-n-slate-12 mt-0 mb-1">
            {{ t('WEEKLY_OPS_REPORTS.NO_CONTACT.TITLE') }}
          </h3>
          <p class="text-sm text-n-slate-11 mb-4">
            {{ t('WEEKLY_OPS_REPORTS.NO_CONTACT.DESCRIPTION') }}
          </p>

          <div v-if="isLoadingNoContact" class="flex justify-center py-8">
            <Spinner />
          </div>
          <template v-else>
            <div
              v-if="!noContactRows.length"
              class="text-sm text-n-slate-11 py-4 text-center"
            >
              {{ t('WEEKLY_OPS_REPORTS.NO_CONTACT.EMPTY') }}
            </div>
            <table v-else class="woot-table w-full text-sm">
              <thead>
                <tr class="text-left text-n-slate-11">
                  <th class="py-1 pr-3 font-medium">
                    {{ t('WEEKLY_OPS_REPORTS.AUDIT.TABLE.ZOHO_ID') }}
                  </th>
                  <th class="py-1 pr-3 font-medium">
                    {{ t('WEEKLY_OPS_REPORTS.AUDIT.TABLE.NAME') }}
                  </th>
                  <th class="py-1 pr-3 font-medium">
                    {{ t('WEEKLY_OPS_REPORTS.NO_CONTACT.TABLE.PHONE') }}
                  </th>
                  <th class="py-1 pr-3 font-medium">
                    {{ t('WEEKLY_OPS_REPORTS.AUDIT.TABLE.SOURCE') }}
                  </th>
                  <th class="py-1 pr-3 font-medium">
                    {{ t('WEEKLY_OPS_REPORTS.NO_CONTACT.TABLE.OWNER') }}
                  </th>
                  <th class="py-1 pr-3 font-medium">
                    {{ t('WEEKLY_OPS_REPORTS.AUDIT.TABLE.CREATED_AT') }}
                  </th>
                  <th class="py-1 font-medium">
                    {{ t('WEEKLY_OPS_REPORTS.NO_CONTACT.TABLE.HOURS') }}
                  </th>
                </tr>
              </thead>
              <tbody>
                <tr
                  v-for="row in noContactRows"
                  :key="row.zoho_lead_id"
                  class="border-t border-n-container text-n-slate-12"
                >
                  <td class="py-1.5 pr-3">{{ row.zoho_lead_id }}</td>
                  <td class="py-1.5 pr-3">{{ row.nombre || '—' }}</td>
                  <td class="py-1.5 pr-3">{{ row.telefono || '—' }}</td>
                  <td class="py-1.5 pr-3">{{ row.fuente || '—' }}</td>
                  <td class="py-1.5 pr-3">{{ row.dueno || '—' }}</td>
                  <td class="py-1.5 pr-3">{{ row.creado || '—' }}</td>
                  <td class="py-1.5">{{ row.horas_sin_contacto ?? '—' }}</td>
                </tr>
              </tbody>
            </table>
            <PaginationFooter
              v-if="noContactRows.length"
              class="mt-2 !px-0"
              :current-page="noContactPage"
              :total-items="noContactTotalCount"
              :items-per-page="noContactData?.per_page || 25"
              @update:current-page="goToNoContactPage"
            />
          </template>
        </div>
      </template>
    </div>
  </div>
</template>
