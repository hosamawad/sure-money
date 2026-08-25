import { Controller } from "@hotwired/stimulus";
import * as d3 from "d3";
import { CHART_TOOLTIP_CLASSES } from "utils/chart_tooltip";
import { buildDateRangeTransactionsUrl } from "utils/transactions_filter_url";

// Same categorical palette used for category badges/avatars (app/models/category.rb::COLORS),
// cycled by calendar month so a given month keeps the same color across chart redraws.
const MONTH_COLORS = [
  "#e99537",
  "#4da568",
  "#6471eb",
  "#db5a54",
  "#df4e92",
  "#c44fe9",
  "#eb5429",
  "#61c9ea",
  "#805dee",
  "#6ad28a",
];

// Connects to data-controller="bar-chart"
// Expects dataValue = [{ month: "2026-01-01", month_formatted: "Jan 2026", amount: "1234.56", start_date: "2026-01-01", end_date: "2026-01-31" }, ...]
export default class extends Controller {
  static values = {
    data: Array,
    currency: { type: String, default: "USD" },
    transactionsPath: { type: String, default: "/transactions" },
  };

  _d3SvgMemo = null;
  _d3GroupMemo = null;
  _d3Tooltip = null;
  _d3InitialContainerWidth = 0;
  _d3InitialContainerHeight = 0;
  _points = [];
  _resizeObserver = null;

  _margin = { top: 28, right: 8, bottom: 28, left: 8 };

  connect() {
    this._install();
    document.addEventListener("turbo:load", this._reinstall);
    this._setupResizeObserver();
  }

  disconnect() {
    this._teardown();
    document.removeEventListener("turbo:load", this._reinstall);
    this._resizeObserver?.disconnect();
  }

  _reinstall = () => {
    this._teardown();
    this._install();
  };

  _teardown() {
    this._d3SvgMemo = null;
    this._d3GroupMemo = null;
    this._d3Tooltip = null;
    this._d3Container.selectAll("*").remove();
  }

  _install() {
    this._points = (this.dataValue || []).map((d, i) => ({
      month: d.month,
      month_formatted: d.month_formatted,
      amount: Number(d.amount),
      income: Number(d.income ?? 0),
      bills_utilities: Number(d.bills_utilities ?? 0),
      start_date: d.start_date,
      end_date: d.end_date,
      color: MONTH_COLORS[new Date(`${d.month}T00:00:00`).getMonth() % MONTH_COLORS.length],
    }));
    this._d3InitialContainerWidth = this._d3Container.node().clientWidth;
    this._d3InitialContainerHeight = this._d3Container.node().clientHeight;
    this._draw();
  }

  _draw() {
    const minWidth = 50;
    const minHeight = 50;

    if (
      this._d3ContainerWidth < minWidth ||
      this._d3ContainerHeight < minHeight
    ) {
      return;
    }

    const hasAnySpend = this._points.some((d) => d.amount > 0);

    if (this._points.length === 0 || !hasAnySpend) {
      this._drawEmpty();
    } else {
      this._drawChart();
    }
  }

  _drawEmpty() {
    this._d3Group
      .append("line")
      .attr("x1", 0)
      .attr("y1", this._d3ContainerHeight)
      .attr("x2", this._d3ContainerWidth)
      .attr("y2", this._d3ContainerHeight)
      .attr("stroke", "var(--color-gray-300)")
      .attr("stroke-dasharray", "4, 4");
  }

  _drawChart() {
    this._drawZeroBaseline();
    this._drawBars();
    this._drawValueLabels();
    this._drawXAxisLabels();
    this._drawTooltip();
  }

  // Only when something dips below zero — with an all-positive series the bars already
  // sit on the axis and a second line there would just be noise.
  _drawZeroBaseline() {
    if (!this._points.some((d) => d.amount < 0)) return;

    this._d3Group
      .append("line")
      .attr("x1", 0)
      .attr("x2", this._d3ContainerWidth)
      .attr("y1", this._d3YScale(0))
      .attr("y2", this._d3YScale(0))
      .attr("stroke", "var(--color-gray-400)")
      .attr("stroke-width", 1);
  }

  _drawBars() {
    this._d3Group
      .selectAll(".spend-bar")
      .data(this._points)
      .join("rect")
      .attr("x", (d) => this._d3XScale(d.month))
      .attr("width", this._d3XScale.bandwidth())
      .attr("y", (d) => this._d3YScale(Math.max(d.amount, 0)))
      .attr("height", (d) =>
        Math.abs(this._d3YScale(d.amount) - this._d3YScale(0)),
      )
      .attr("rx", 4)
      .attr("class", "spend-bar")
      .attr("fill", (d) => d.color)
      .style("cursor", "pointer")
      .on("mousemove", (event, d) => this._showTooltip(event, d))
      .on("mouseleave", () => this._hideTooltip())
      .on("click", (event, d) => this._goToMonth(d));
  }

  _drawValueLabels() {
    this._d3Group
      .selectAll(".spend-bar-label")
      .data(this._points)
      .join("text")
      .attr("class", "spend-bar-label text-primary")
      .style("fill", "currentColor")
      .style("font-size", "11px")
      .style("font-weight", "600")
      .style("pointer-events", "none")
      .attr("text-anchor", "middle")
      .attr(
        "x",
        (d) => this._d3XScale(d.month) + this._d3XScale.bandwidth() / 2,
      )
      // Positive labels sit above the bar, negative ones below it, so a label never
      // lands on top of the zero baseline or inside its own bar.
      .attr("y", (d) =>
        d.amount < 0
          ? this._d3YScale(d.amount) + 14
          : this._d3YScale(d.amount) - 8,
      )
      .text((d) => (d.amount === 0 ? "" : this._formatCurrency(d.amount)));
  }

  _drawXAxisLabels() {
    this._d3Group
      .append("g")
      .attr("transform", `translate(0,${this._d3ContainerHeight})`)
      .call(d3.axisBottom(this._d3XScale).tickSize(0))
      .call((g) => g.select(".domain").remove())
      .selectAll("text")
      .attr("class", "text-secondary")
      .style("fill", "currentColor")
      .style("font-size", "11px")
      .attr("dy", "1em")
      .text((month) => {
        const point = this._points.find((d) => d.month === month);
        return point ? this._xAxisLabel(point) : "";
      });
  }

  // Show "Jan" normally, but "Jan '26" whenever the year changes from the
  // previous bar (including the very first bar), so a 12-month window that
  // spans a calendar-year boundary is never ambiguous.
  _xAxisLabel(point) {
    const monthAbbr = point.month_formatted.split(" ")[0];
    const index = this._points.findIndex((d) => d.month === point.month);
    const prevYear =
      index > 0 ? this._points[index - 1].month_formatted.split(" ")[1] : null;
    const year = point.month_formatted.split(" ")[1];

    return year !== prevYear ? `${monthAbbr} '${year.slice(2)}` : monthAbbr;
  }

  _drawTooltip() {
    this._d3Tooltip = d3
      .select(`#${this.element.id}`)
      .append("div")
      .attr("class", `${CHART_TOOLTIP_CLASSES} opacity-0 top-0`);
  }

  _showTooltip(event, d) {
    const estimatedTooltipWidth = 200;
    const pageWidth = document.body.clientWidth;
    const tooltipX = event.pageX + 10;
    const overflowX = tooltipX + estimatedTooltipWidth - pageWidth;
    const adjustedX = overflowX > 0 ? event.pageX - overflowX - 20 : tooltipX;

    this._d3Tooltip
      .html(
        `
        <div class="text-xs text-secondary mb-2">${d.month_formatted}</div>
        ${this._tooltipRow("Income", d.income, "var(--color-green-500)")}
        ${this._tooltipRow("Bills &amp; Utilities", d.bills_utilities, "var(--color-gray-400)")}
        ${this._tooltipRow("Spending", d.amount, d.color)}
        <div class="text-xs text-secondary mt-2">Click to view transactions</div>
      `,
      )
      .style("opacity", 1)
      .style("left", `${adjustedX}px`)
      .style("top", `${event.pageY - 10}px`);
  }

  // Income, bills and spending are reported separately -- the same three series
  // RocketMoney shows -- so a month can be compared line by line rather than as one
  // blended number.
  _tooltipRow(label, value, color) {
    return `
      <div class="flex items-center gap-2 text-sm">
        <span style="background:${color}" class="w-2 h-2 rounded-full shrink-0"></span>
        <span class="text-secondary">${label}</span>
        <span class="ml-auto font-medium tabular-nums text-primary">${this._formatCurrency(value)}</span>
      </div>`;
  }

  _hideTooltip() {
    this._d3Tooltip?.style("opacity", 0);
  }

  _goToMonth(d) {
    if (!d.start_date || !d.end_date) return;

    Turbo.visit(
      buildDateRangeTransactionsUrl({
        startDate: d.start_date,
        endDate: d.end_date,
        basePath: this.transactionsPathValue,
      }),
    );
  }

  _formatCurrency(amount) {
    return new Intl.NumberFormat(undefined, {
      style: "currency",
      currency: this.currencyValue,
      maximumFractionDigits: 0,
    }).format(amount);
  }

  get _d3ContainerWidth() {
    return (
      this._d3InitialContainerWidth - this._margin.left - this._margin.right
    );
  }

  get _d3ContainerHeight() {
    return (
      this._d3InitialContainerHeight - this._margin.top - this._margin.bottom
    );
  }

  get _d3Container() {
    return d3.select(this.element);
  }

  get _d3Svg() {
    if (!this._d3SvgMemo) {
      this._d3SvgMemo = this._d3Container
        .append("svg")
        .attr("width", this._d3InitialContainerWidth)
        .attr("height", this._d3InitialContainerHeight)
        .attr("viewBox", [
          0,
          0,
          this._d3InitialContainerWidth,
          this._d3InitialContainerHeight,
        ]);
    }
    return this._d3SvgMemo;
  }

  get _d3Group() {
    if (!this._d3GroupMemo) {
      this._d3GroupMemo = this._d3Svg
        .append("g")
        .attr("transform", `translate(${this._margin.left},${this._margin.top})`);
    }
    return this._d3GroupMemo;
  }

  get _d3XScale() {
    return d3
      .scaleBand()
      .domain(this._points.map((d) => d.month))
      .range([0, this._d3ContainerWidth])
      .padding(0.35);
  }

  get _d3YScale() {
    const maxAmount = d3.max(this._points, (d) => d.amount) || 0;
    const minAmount = d3.min(this._points, (d) => d.amount) || 0;
    // Headroom on both ends so the value labels clear the bar caps. The domain only
    // dips below zero when a month actually is negative, so an all-positive series
    // still sits flat on the baseline.
    return d3
      .scaleLinear()
      .domain([Math.min(minAmount * 1.3, 0), Math.max(maxAmount * 1.25, 1)])
      .rangeRound([this._d3ContainerHeight, 0]);
  }

  _setupResizeObserver() {
    this._resizeObserver = new ResizeObserver(() => {
      this._reinstall();
    });
    this._resizeObserver.observe(this.element);
  }
}
