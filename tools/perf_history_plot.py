"""Performance history: heatmap layout (pure) and rendering (matplotlib, imported lazily).

One image is a 2 by 2 grid of panels, one per package (binary, decimal, decimal_gda,
interval): rows are operations, columns precisions, the colour is a ratio on a log scale
with a diverging blue / red palette around 1, the value is printed in every cell, a cell
without data is hatched with its reason ("no counterpart", "base only", "head only").

Palette (dataviz skill; diverging pair blue <-> red with the gray midpoint `#f0efec`): the
arms were checked with `validate_palette.js --ordinal --mode light` (lightness monotone,
adjacent steps apart, single hue; the lightest step beside the midpoint is the "near 1" end
that a sequential encoding lets recede) and the two poles `#1c5cab` and `#9e3432` pass the
colour-blind and normal-vision floors. Values are printed in the cells and the target is an
outline, so colour never carries a value alone.
"""

from __future__ import annotations

import csv
import math
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Iterable, Optional

from perf_history_model import Case, Comparison, Key, Run, verdict_of

PACKAGES = ("binary", "decimal", "decimal_gda", "interval")
UNITS = {"binary": "bits", "decimal": "digits", "decimal_gda": "digits", "interval": "bits"}
OP_ORDER = ("add", "sub", "mul", "div", "sqrt", "exp", "ln", "log10", "sin", "pow", "pown")
BLUE = ("#104281", "#1c5cab", "#2a78d6", "#5598e7", "#9ec5f4")  # dark to light
RED = ("#762221", "#9e3432", "#c74845", "#dd716a", "#f1aea8")
MID = "#f0efec"
INK, MUTED, SURFACE = "#0b0b0b", "#52514e", "#fcfcfb"
TARGET = 3.0


@dataclass(frozen=True)
class CellView:
    text: str
    value: Optional[float]  # None: hatched
    outline: bool = False
    low: Optional[float] = None
    high: Optional[float] = None
    status: str = ""


@dataclass(frozen=True)
class Panel:
    package: str
    title: str
    ops: tuple[str, ...]
    sizes: tuple[int, ...]
    cells: dict[tuple[str, int], CellView]
    unit: str


@dataclass(frozen=True)
class ReferenceSet:
    name: str
    packages: dict[str, dict[str, str]]  # package -> {"library": ..., "label": template}
    mark_target: bool
    title: str


def reference_set_from_json(doc: dict[str, Any], name: str) -> ReferenceSet:
    sets = doc["sets"]
    if name not in sets:
        raise ValueError(f"unknown reference set {name!r}; known: {', '.join(sorted(sets))}")
    s = sets[name]
    return ReferenceSet(name, {p: dict(v) for p, v in s["packages"].items()}, bool(s.get("mark_target", False)),
                        str(s.get("title", name)))


def op_rank(op: str) -> int:
    return OP_ORDER.index(op) if op in OP_ORDER else len(OP_ORDER)


def axes(keys: Iterable[tuple[str, int]]) -> tuple[tuple[str, ...], tuple[int, ...]]:
    ks = list(keys)
    return (tuple(sorted({o for o, _ in ks}, key=lambda o: (op_rank(o), o))), tuple(sorted({n for _, n in ks})))


def format_ratio(value: float) -> str:
    return f"{value:.2f}" if value < 100 else f"{value:.0f}"


def past_panels(comparison: Comparison, base_label: str = "base", head_label: str = "head") -> tuple[Panel, ...]:
    """Panels of the ratio head / base. Cells on one side only are hatched with that reason."""
    panels: list[Panel] = []
    for package in PACKAGES:
        cells: dict[tuple[str, int], CellView] = {}
        for r in comparison.rows:
            if r.key[0] == package:
                cells[(r.key[1], r.key[2])] = CellView(format_ratio(r.ratio), r.ratio, False, r.low, r.high)
        for keys, reason in ((comparison.only_base, f"{base_label} only"), (comparison.only_head, f"{head_label} only")):
            for key in keys:
                if key[0] == package and (key[1], key[2]) not in cells:
                    cells[(key[1], key[2])] = CellView(reason, None)
        ops, sizes = axes(cells)
        panels.append(Panel(package, package, ops, sizes, cells, UNITS[package]))
    return tuple(panels)


def reference_grid(package: str) -> tuple[tuple[str, ...], tuple[int, ...]]:
    ops = ("add", "mul", "div", "sqrt", "exp", "ln") + (("sin",) if package in ("binary", "interval") else ())
    sizes = (53, 128, 512, 2048, 8192) if UNITS[package] == "bits" else (16, 34, 100, 1000)
    return ops, sizes


class _Versions(dict[str, str]):
    """Format arguments of a label: a library whose version the run did not record says so."""

    def __missing__(self, key: str) -> str:
        return "(version not recorded)"


def panel_title(package: str, spec: dict[str, str], run: Run) -> str:
    label = spec.get("label", spec["library"]).format_map(_Versions({**run.toolchain, "library": spec["library"]}))
    context = run.reference_contexts.get(spec["library"] + ":" + package, run.reference_contexts.get(spec["library"], ""))
    return f"{package} against {label}" + (f" ({context})" if context else "")


def reference_panels(cases: Iterable[Case], ref_set: ReferenceSet, run: Run, variant: str = "") -> tuple[Panel, ...]:
    """Panels of floating / reference net ratios. A package of the set without a measured
    reference result for a cell is hatched `no counterpart`."""
    by_key: dict[Key, Case] = {c.key: c for c in cases if c.variant == variant}
    panels: list[Panel] = []
    for package in PACKAGES:
        spec = ref_set.packages.get(package)
        ops, sizes = reference_grid(package)
        cells: dict[tuple[str, int], CellView] = {}
        for op in ops:
            for size in sizes:
                found = [c for k, c in by_key.items() if k[0] == package and k[1] == op and k[2] == size]
                ref = next((r for c in found for r in c.references if spec and r.library == spec["library"]), None)
                if ref is None:
                    cells[(op, size)] = CellView("no counterpart", None)
                else:
                    # The baseline also checks interval width and positivity. The
                    # ratio alone cannot recover its verdict for a noisy case.
                    status = ref.status or verdict_of(ref.ratio_high, ref.ratio, TARGET)
                    text = format_ratio(ref.ratio) + (" ?" if status == "unresolved" else "")
                    outline = ref_set.mark_target and ref.ratio_high > TARGET
                    cells[(op, size)] = CellView(text, ref.ratio, outline, ref.ratio_low, ref.ratio_high, status)
        title = panel_title(package, spec, run) if spec else f"{package}: no reference in this set"
        panels.append(Panel(package, title, ops, sizes, cells, UNITS[package]))
    return tuple(panels)


def csv_rows(panels: Iterable[Panel]) -> list[list[str]]:
    rows = [["package", "op", "precision", "value", "low", "high", "status", "note"]]
    for p in panels:
        for op in p.ops:
            for size in p.sizes:
                c = p.cells.get((op, size))
                if c is None:
                    rows.append([p.package, op, str(size), "", "", "", "", "no counterpart"])
                elif c.value is None:
                    rows.append([p.package, op, str(size), "", "", "", "", c.text])
                else:
                    rows.append([p.package, op, str(size), f"{c.value:.4f}",
                                 "" if c.low is None else f"{c.low:.4f}", "" if c.high is None else f"{c.high:.4f}",
                                 c.status, ""])
    return rows


def write_csv(panels: Iterable[Panel], path: Path) -> None:
    with path.open("w", newline="") as handle:
        csv.writer(handle).writerows(csv_rows(panels))


def colour_position(value: float, span: float) -> float:
    """Position 0..1 on the diverging scale: 0.5 is ratio 1; ratio 1/span and span are the
    ends, on a log scale (the value is clipped to the range)."""
    clipped = min(max(value, 1.0 / span), span)
    return 0.5 + 0.5 * math.log(clipped) / math.log(span)


def text_colour(luminance: float) -> str:
    return "#ffffff" if luminance < 0.42 else INK


def render(panels: tuple[Panel, ...], out: Path, title: str, mode: str, span: float,
           notes: tuple[str, ...] = ()) -> None:
    """Draw the panels (matplotlib is imported here so the rest of the tool needs none)."""
    try:
        import matplotlib

        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
        from matplotlib.colors import LinearSegmentedColormap, Normalize
        from matplotlib.patches import Patch, Rectangle
    except ImportError as error:  # pragma: no cover - environment
        raise SystemExit("heatmap needs matplotlib (pip install matplotlib); the rest of the tool does not") from error
    cmap = LinearSegmentedColormap.from_list("bwr_diverging", list(BLUE) + [MID] + list(RED[::-1]))
    fig, axs = plt.subplots(2, 2, figsize=(13, 9.8), facecolor=SURFACE)
    for ax, panel in zip(axs.flat, panels):
        ax.set_facecolor(SURFACE)
        if not panel.ops:
            ax.axis("off")
            ax.set_title(panel.title, loc="left", color=INK, fontsize=11)
            ax.text(0.5, 0.5, "no data", ha="center", va="center", color=MUTED, transform=ax.transAxes)
            continue
        for r, op in enumerate(panel.ops):
            for c, size in enumerate(panel.sizes):
                cell = panel.cells.get((op, size))
                if cell is None or cell.value is None or cell.value <= 0:
                    ax.add_patch(Rectangle((c, r), 1, 1, facecolor=SURFACE, edgecolor=MUTED, hatch="///", linewidth=0.6))
                    ax.text(c + 0.5, r + 0.5, cell.text if cell else "no counterpart", ha="center", va="center",
                            fontsize=7, color=MUTED)
                    continue
                rgba = cmap(colour_position(cell.value, span))
                ax.add_patch(Rectangle((c, r), 1, 1, facecolor=rgba, edgecolor=SURFACE, linewidth=2))
                if cell.outline:
                    ax.add_patch(Rectangle((c + 0.04, r + 0.04), 0.92, 0.92, fill=False, edgecolor=INK, linewidth=1.8))
                lum = 0.2126 * rgba[0] + 0.7152 * rgba[1] + 0.0722 * rgba[2]
                ax.text(c + 0.5, r + 0.5, cell.text, ha="center", va="center", fontsize=9, color=text_colour(lum),
                        fontweight="bold" if cell.outline else "normal")
        ax.set_xlim(0, len(panel.sizes))
        ax.set_ylim(len(panel.ops), 0)
        ax.set_xticks([i + 0.5 for i in range(len(panel.sizes))], [str(s) for s in panel.sizes], color=MUTED)
        ax.set_yticks([i + 0.5 for i in range(len(panel.ops))], list(panel.ops), color=INK)
        ax.set_xlabel(panel.unit, color=MUTED)
        ax.tick_params(length=0)
        for side in ax.spines.values():
            side.set_visible(False)
        ax.set_title(panel.title, loc="left", color=INK, fontsize=11)
    ticks = sorted({t for t in (1 / span, 0.5, 1.0, 2.0, TARGET, span) if 1 / span <= t <= span})
    cax = fig.add_axes((0.25, 0.155, 0.5, 0.016))
    colorbar = fig.colorbar(plt.cm.ScalarMappable(norm=Normalize(0, 1), cmap=cmap), cax=cax, orientation="horizontal")
    colorbar.set_ticks([colour_position(t, span) for t in ticks], labels=[f"{t:.2g}" for t in ticks])
    colorbar.ax.tick_params(colors=MUTED, length=2)
    colorbar.outline.set_visible(False)  # type: ignore[operator]
    low, high = ("head faster", "head slower") if mode == "past" else ("floating faster", "floating slower")
    colorbar.set_label(f"ratio, log scale (blue: {low}; red: {high}; gray: 1)", color=MUTED)
    handles = [Patch(facecolor=SURFACE, edgecolor=MUTED, hatch="///", label="no data (reason in the cell)")]
    if any(c.outline for p in panels for c in p.cells.values()):
        handles.append(Patch(facecolor="none", edgecolor=INK, linewidth=1.8, label="upper end of the 95% interval above 3"))
    if any(c.status == "unresolved" for p in panels for c in p.cells.values()):
        handles.append(Patch(visible=False, label="?  unresolved (excluded from targets met)"))
    fig.legend(handles=handles, loc="lower center", ncol=len(handles), frameon=False, bbox_to_anchor=(0.5, 0.05), labelcolor=MUTED, fontsize=9)
    fig.text(0.05, 0.012, "\n".join(notes), color=MUTED, fontsize=8, va="bottom", ha="left")
    fig.suptitle(title, x=0.05, ha="left", color=INK, fontsize=13)
    fig.subplots_adjust(left=0.07, right=0.97, top=0.9, bottom=0.24, hspace=0.38, wspace=0.25)
    out.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out, dpi=150, facecolor=SURFACE)
    plt.close(fig)
