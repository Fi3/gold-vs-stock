#!/usr/bin/env python3

"""
Build a monthly long-run market panel using only free public data.

Outputs:
- market_panel_monthly_longrun.csv

The script also updates index.html by inlining the generated CSV between
marker comments so the Elm app can boot without fetching local files.
"""

from __future__ import annotations

import io
import sys
from decimal import Decimal, InvalidOperation
from pathlib import Path

import pandas as pd
import requests
from dbnomics import fetch_series


START_DATE = "1871-01-01"
USER_AGENT = "market-panel-longrun-builder/1.0"
INDEX_INLINE_START = "<!-- MARKET_PANEL_CSV_START -->"
INDEX_INLINE_END = "<!-- MARKET_PANEL_CSV_END -->"
INDEX_PATH = Path(__file__).resolve().parent / "index.html"
OUTPUT_CSV_PATH = Path(__file__).resolve().parent / "market_panel_monthly_longrun.csv"

OFFICIAL_GOLD_20_67_LAST_MONTH = pd.Timestamp("1933-12-31")
OFFICIAL_GOLD_35_00_LAST_MONTH = pd.Timestamp("1967-12-31")

SHILLER_XLS_URLS = [
    "https://img1.wsimg.com/blobby/go/e5e77e0b-59d1-44d9-ab25-4763ac982e53/downloads/3228b83a-7bad-4e69-b405-71e3a1ca6351/ie_data.xls?ver=1772737019751",
    "http://www.econ.yale.edu/~shiller/data/ie_data.xls",
    "https://www.econ.yale.edu/~shiller/data/ie_data.xls",
]
SHILLER_TIMEOUT_SECONDS = 20
FRED_FEDFUNDS_CSV_URL = "https://fred.stlouisfed.org/graph/fredgraph.csv?id=FEDFUNDS"


def download_url_content(urls: str | list[str], timeout: int = 60) -> bytes:
    if isinstance(urls, str):
        urls = [urls]

    errors: list[str] = []
    with requests.Session() as session:
        session.headers.update({"User-Agent": USER_AGENT})
        for url in urls:
            try:
                response = session.get(url, timeout=timeout)
                response.raise_for_status()
                return response.content
            except requests.RequestException as exc:
                errors.append(f"{url} -> {exc}")

    raise RuntimeError(f"Unable to download source data: {'; '.join(errors)}")


def ensure_datetime_index(df: pd.DataFrame, date_col: str = "date") -> pd.DataFrame:
    df = df.copy()
    dt = pd.to_datetime(df[date_col], errors="coerce", utc=True)
    df[date_col] = dt.dt.tz_localize(None).dt.normalize()
    return (
        df.dropna(subset=[date_col])
        .drop_duplicates(subset=[date_col], keep="last")
        .sort_values(date_col)
        .reset_index(drop=True)
    )


def find_first_column(columns: pd.Index, candidates: list[str], source_name: str) -> str:
    normalized = {str(col).strip().lower(): col for col in columns}
    for candidate in candidates:
        match = normalized.get(candidate.lower())
        if match is not None:
            return str(match)
    raise RuntimeError(f"Unexpected {source_name} columns: {list(columns)}")


def decimal_year_to_month_end(value: float) -> pd.Timestamp | pd.NaT:
    try:
        if pd.isna(value):
            return pd.NaT
        decimal_value = Decimal(str(value))
        year = int(decimal_value)
        month = int((decimal_value - Decimal(year)) * 100)
        if month < 1 or month > 12:
            return pd.NaT
        return pd.Timestamp(year=year, month=month, day=1) + pd.offsets.MonthEnd(0)
    except (InvalidOperation, ValueError, TypeError):
        return pd.NaT


def locate_shiller_sheet(xls: pd.ExcelFile) -> tuple[str, int]:
    required = {"Date", "P", "D", "CPI"}
    for sheet_name in xls.sheet_names:
        raw = pd.read_excel(xls, sheet_name=sheet_name, header=None)
        for row_index in range(min(50, len(raw))):
            row_values = {str(value).strip() for value in raw.iloc[row_index].tolist()}
            if required.issubset(row_values):
                return sheet_name, row_index
    raise RuntimeError("Could not locate the Shiller data header row.")


def download_shiller_monthly_panel(start_date: str) -> pd.DataFrame:
    content = download_url_content(SHILLER_XLS_URLS, timeout=SHILLER_TIMEOUT_SECONDS)
    xls = pd.ExcelFile(io.BytesIO(content), engine="xlrd")
    sheet_name, header_row = locate_shiller_sheet(xls)
    shiller = pd.read_excel(xls, sheet_name=sheet_name, header=header_row)

    date_col = find_first_column(shiller.columns, ["Date"], "Shiller")
    price_col = find_first_column(shiller.columns, ["P"], "Shiller")
    dividend_col = find_first_column(shiller.columns, ["D"], "Shiller")
    cpi_col = find_first_column(shiller.columns, ["CPI"], "Shiller")
    gs10_col = find_first_column(shiller.columns, ["Rate GS10"], "Shiller")

    shiller = shiller[[date_col, price_col, dividend_col, cpi_col, gs10_col]].copy()
    shiller.columns = [
        "decimal_date",
        "sp500_close",
        "sp500_dividend_monthly",
        "cpi",
        "rate_gs10_shiller",
    ]

    for column in [
        "decimal_date",
        "sp500_close",
        "sp500_dividend_monthly",
        "cpi",
        "rate_gs10_shiller",
    ]:
        shiller[column] = pd.to_numeric(shiller[column], errors="coerce")

    shiller = shiller.dropna(subset=["decimal_date", "sp500_close"])
    shiller["date"] = shiller["decimal_date"].apply(decimal_year_to_month_end)
    shiller = shiller.dropna(subset=["date"])
    shiller = ensure_datetime_index(shiller, "date")
    shiller = shiller[shiller["date"] >= pd.Timestamp(start_date)].reset_index(drop=True)

    shiller["sp500_price_monthly_shiller"] = shiller["sp500_close"]
    # The Shiller workbook often publishes the latest price rows before the
    # corresponding dividend cells are populated. Carry the last known
    # dividend amount forward so the newest market datapoints remain usable,
    # then recompute yield against each month's current price.
    shiller["sp500_dividend_monthly"] = shiller["sp500_dividend_monthly"].ffill()
    shiller["sp500_dividend_yield_monthly"] = (
        shiller["sp500_dividend_monthly"] / shiller["sp500_price_monthly_shiller"]
    )

    return shiller[
        [
            "date",
            "sp500_close",
            "sp500_price_monthly_shiller",
            "sp500_dividend_monthly",
            "sp500_dividend_yield_monthly",
            "cpi",
            "rate_gs10_shiller",
        ]
    ].copy()


def download_fed_funds_monthly(start_date: str) -> pd.DataFrame:
    try:
        fed_funds = pd.read_csv(FRED_FEDFUNDS_CSV_URL)
    except Exception:
        content = download_url_content(FRED_FEDFUNDS_CSV_URL)
        fed_funds = pd.read_csv(io.BytesIO(content))

    date_col = find_first_column(
        fed_funds.columns,
        ["DATE", "date", "observation_date"],
        "FRED FEDFUNDS",
    )
    rate_col = find_first_column(
        fed_funds.columns,
        ["FEDFUNDS", "fedfunds"],
        "FRED FEDFUNDS",
    )

    fed_funds = fed_funds[[date_col, rate_col]].rename(
        columns={date_col: "date", rate_col: "fed_funds_rate_actual"}
    )
    fed_funds = ensure_datetime_index(fed_funds, "date")
    fed_funds["date"] = fed_funds["date"] + pd.offsets.MonthEnd(0)
    fed_funds = ensure_datetime_index(fed_funds, "date")
    fed_funds["fed_funds_rate_actual"] = pd.to_numeric(
        fed_funds["fed_funds_rate_actual"], errors="coerce"
    )
    fed_funds = fed_funds[fed_funds["date"] >= pd.Timestamp(start_date)].reset_index(drop=True)
    return fed_funds


def download_gold_lbma_monthly(start_date: str) -> pd.DataFrame:
    gold = fetch_series("LBMA/gold_D/gold_D_USD_PM")

    period_col = "period" if "period" in gold.columns else "original_period"
    value_col = "value" if "value" in gold.columns else "original_value"

    gold = gold[[period_col, value_col]].rename(
        columns={period_col: "fix_date", value_col: "gold_market_close_usd_pm"}
    )
    gold = ensure_datetime_index(gold, "fix_date")
    gold["gold_market_close_usd_pm"] = pd.to_numeric(
        gold["gold_market_close_usd_pm"], errors="coerce"
    )
    gold = gold[gold["fix_date"] >= pd.Timestamp(start_date)].reset_index(drop=True)
    gold["date"] = gold["fix_date"] + pd.offsets.MonthEnd(0)

    gold = (
        gold.sort_values("fix_date")
        .dropna(subset=["gold_market_close_usd_pm"])
        .drop_duplicates(subset=["date"], keep="last")
        .reset_index(drop=True)
    )

    return gold[["date", "gold_market_close_usd_pm"]].copy()


def build_gold_longrun_panel(all_months: pd.DataFrame, lbma_gold: pd.DataFrame) -> pd.DataFrame:
    gold = all_months[["date"]].copy()
    gold["gold_close_usd_pm"] = pd.Series(index=gold.index, dtype="float64")
    gold["gold_price_source"] = pd.Series(index=gold.index, dtype="object")

    before_1934 = gold["date"] <= OFFICIAL_GOLD_20_67_LAST_MONTH
    between_1934_and_1967 = (gold["date"] > OFFICIAL_GOLD_20_67_LAST_MONTH) & (
        gold["date"] <= OFFICIAL_GOLD_35_00_LAST_MONTH
    )

    gold.loc[before_1934, "gold_close_usd_pm"] = 20.67
    gold.loc[before_1934, "gold_price_source"] = "OFFICIAL_USD_20_67"

    gold.loc[between_1934_and_1967, "gold_close_usd_pm"] = 35.00
    gold.loc[between_1934_and_1967, "gold_price_source"] = "OFFICIAL_USD_35_00"

    gold = gold.merge(lbma_gold, on="date", how="left")
    has_market_gold = gold["gold_market_close_usd_pm"].notna()
    gold.loc[has_market_gold, "gold_close_usd_pm"] = gold.loc[
        has_market_gold, "gold_market_close_usd_pm"
    ]
    gold.loc[has_market_gold, "gold_price_source"] = "LBMA_USD_PM_MONTH_END"

    return gold[["date", "gold_close_usd_pm", "gold_price_source"]].copy()


def build_rate_panel(
    all_months: pd.DataFrame, shiller: pd.DataFrame, fed_funds: pd.DataFrame
) -> pd.DataFrame:
    rates = all_months.merge(
        shiller[["date", "rate_gs10_shiller"]],
        on="date",
        how="left",
    ).merge(
        fed_funds,
        on="date",
        how="left",
    )

    rates["fed_funds_rate"] = rates["fed_funds_rate_actual"].combine_first(
        rates["rate_gs10_shiller"]
    )
    rates["fed_funds_rate_source"] = "GS10_PROXY"
    rates.loc[rates["fed_funds_rate_actual"].notna(), "fed_funds_rate_source"] = "FEDFUNDS"

    return rates[["date", "fed_funds_rate", "fed_funds_rate_source"]].copy()


def build_monthly_panel(
    shiller: pd.DataFrame, gold: pd.DataFrame, rates: pd.DataFrame
) -> pd.DataFrame:
    panel = shiller.merge(gold, on="date", how="left").merge(rates, on="date", how="left")
    panel["month_end"] = panel["date"]

    ordered_columns = [
        "date",
        "sp500_close",
        "gold_close_usd_pm",
        "fed_funds_rate",
        "fed_funds_rate_source",
        "gold_price_source",
        "month_end",
        "sp500_price_monthly_shiller",
        "sp500_dividend_monthly",
        "sp500_dividend_yield_monthly",
        "cpi",
        "rate_gs10_shiller",
    ]

    panel = panel[ordered_columns].copy()
    panel = ensure_datetime_index(panel, "date")
    panel = panel.dropna(
        subset=[
            "sp500_close",
            "gold_close_usd_pm",
            "fed_funds_rate",
            "sp500_dividend_yield_monthly",
        ]
    ).reset_index(drop=True)
    return panel


def inline_csv_into_index(index_path: Path, csv_path: Path) -> None:
    index_text = index_path.read_text()
    csv_text = csv_path.read_text().rstrip("\n")

    start_index = index_text.find(INDEX_INLINE_START)
    end_index = index_text.find(INDEX_INLINE_END)

    if start_index == -1 or end_index == -1 or start_index >= end_index:
        raise RuntimeError(
            "index.html is missing the MARKET_PANEL_CSV_START / MARKET_PANEL_CSV_END markers."
        )

    before = index_text[: start_index + len(INDEX_INLINE_START)]
    after = index_text[end_index:]
    index_path.write_text(before + "\n" + csv_text + "\n      " + after)


def main() -> None:
    print("Downloading Shiller monthly panel...")
    shiller = download_shiller_monthly_panel(START_DATE)

    print("Downloading LBMA daily gold and collapsing to month-end...")
    lbma_gold = download_gold_lbma_monthly("1968-01-01")

    print("Downloading monthly FEDFUNDS...")
    fed_funds = download_fed_funds_monthly(START_DATE)

    print("Building stitched monthly gold and rate series...")
    all_months = shiller[["date"]].copy()
    gold = build_gold_longrun_panel(all_months, lbma_gold)
    rates = build_rate_panel(all_months, shiller, fed_funds)

    print("Building final monthly long-run panel...")
    panel = build_monthly_panel(shiller, gold, rates)

    OUTPUT_CSV_PATH.write_text(panel.to_csv(index=False))
    inline_csv_into_index(INDEX_PATH, OUTPUT_CSV_PATH)

    print()
    print("Done.")
    print(f"Rows in monthly long-run panel: {len(panel):,}")
    print(f"Date range: {panel['date'].min().date()} -> {panel['date'].max().date()}")
    print("Wrote:")
    print(f"  - {OUTPUT_CSV_PATH.name}")
    print(f"  - updated {INDEX_PATH.name}")
    print()
    print("Columns in market_panel_monthly_longrun.csv:")
    for column_name in panel.columns:
        print(f"  - {column_name}")


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        raise
