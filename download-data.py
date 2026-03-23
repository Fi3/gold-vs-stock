#!/usr/bin/env python3

"""
Build a daily dataset from 1968-01-01 to today with:
- Gold daily close proxy: LBMA Gold Price USD PM
- S&P 500 daily close
- Monthly S&P dividend series and dividend yield (carried onto daily rows by month)
- Daily effective federal funds rate

Outputs:
- market_panel_daily.csv
- sp500_dividend_monthly.csv
"""

from __future__ import annotations

import io
import sys
from decimal import Decimal, InvalidOperation
from pathlib import Path

import pandas as pd
import requests
import yfinance as yf
from dbnomics import fetch_series


START_DATE = "1968-01-01"
USER_AGENT = "market-panel-builder/1.0"
YF_CACHE_DIR = Path(__file__).resolve().parent / ".cache" / "yfinance"

# Official/public source URLs used by the script
SHILLER_XLS_URLS = [
    "https://img1.wsimg.com/blobby/go/e5e77e0b-59d1-44d9-ab25-4763ac982e53/downloads/3228b83a-7bad-4e69-b405-71e3a1ca6351/ie_data.xls?ver=1772737019751",
    "http://www.econ.yale.edu/~shiller/data/ie_data.xls",
    "https://www.econ.yale.edu/~shiller/data/ie_data.xls",
]
SHILLER_TIMEOUT_SECONDS = 15
FRED_DFF_CSV_URL = "https://fred.stlouisfed.org/graph/fredgraph.csv?id=DFF"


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

    joined_errors = "; ".join(errors)
    raise RuntimeError(f"Unable to download source data: {joined_errors}")


def find_first_column(columns: pd.Index, candidates: list[str], source_name: str) -> str:
    normalized = {str(col).strip().lower(): col for col in columns}
    for candidate in candidates:
        match = normalized.get(candidate.lower())
        if match is not None:
            return str(match)
    raise RuntimeError(f"Unexpected {source_name} columns: {list(columns)}")


def download_gold_lbma_pm(start_date: str) -> pd.DataFrame:
    """
    Download LBMA Gold Price daily USD PM from DBnomics.
    This is the cleanest daily gold close proxy for the period you chose.
    """
    # DBnomics Python client returns a pandas DataFrame.
    # Expected columns typically include 'period' and 'value'.
    gold = fetch_series("LBMA/gold_D/gold_D_USD_PM")

    # Be defensive about column names.
    period_col = "period" if "period" in gold.columns else "original_period"
    value_col = "value" if "value" in gold.columns else "original_value"

    gold = gold[[period_col, value_col]].rename(
        columns={period_col: "date", value_col: "gold_close_usd_pm"}
    )
    gold = ensure_datetime_index(gold, "date")
    gold["gold_close_usd_pm"] = pd.to_numeric(gold["gold_close_usd_pm"], errors="coerce")
    gold = gold[gold["date"] >= pd.Timestamp(start_date)].reset_index(drop=True)
    return gold


def download_sp500_close(start_date: str) -> pd.DataFrame:
    """
    Download S&P 500 daily close from Yahoo Finance.
    """
    YF_CACHE_DIR.mkdir(parents=True, exist_ok=True)
    yf.set_tz_cache_location(str(YF_CACHE_DIR))

    spx = yf.download(
        "^GSPC",
        start=start_date,
        progress=False,
        auto_adjust=False,
        actions=False,
    )

    if spx.empty:
        # `download()` can fail if Yahoo changes response formats. `history()`
        # is slower but more resilient for a single ticker.
        spx = yf.Ticker("^GSPC").history(
            start=start_date,
            auto_adjust=False,
            actions=False,
        )

    if spx.empty:
        raise RuntimeError("No S&P 500 data returned from yfinance.")

    # yfinance can return a MultiIndex on columns in some environments.
    if isinstance(spx.columns, pd.MultiIndex):
        if "^GSPC" in spx.columns.get_level_values(-1):
            spx = spx.xs("^GSPC", axis=1, level=-1)
        else:
            spx.columns = spx.columns.get_level_values(0)

    if "Close" not in spx.columns:
        raise RuntimeError(f"Unexpected S&P 500 columns: {list(spx.columns)}")

    spx = spx.reset_index()
    date_col = "Date" if "Date" in spx.columns else spx.columns[0]
    spx = spx[[date_col, "Close"]].rename(columns={date_col: "date", "Close": "sp500_close"})
    spx = ensure_datetime_index(spx, "date")
    spx["sp500_close"] = pd.to_numeric(spx["sp500_close"], errors="coerce")
    return spx


def download_fed_funds_rate(start_date: str) -> pd.DataFrame:
    """
    Download daily effective federal funds rate from FRED.
    """
    try:
        rates = pd.read_csv(FRED_DFF_CSV_URL)
    except Exception:
        content = download_url_content(FRED_DFF_CSV_URL)
        rates = pd.read_csv(io.BytesIO(content))

    date_col = find_first_column(
        rates.columns,
        ["DATE", "date", "observation_date"],
        "FRED",
    )
    rate_col = find_first_column(
        rates.columns,
        ["DFF", "dff"],
        "FRED",
    )

    rates = rates.rename(columns={date_col: "date", rate_col: "fed_funds_rate"})
    rates = ensure_datetime_index(rates, "date")
    rates["fed_funds_rate"] = pd.to_numeric(rates["fed_funds_rate"], errors="coerce")
    rates = rates[rates["date"] >= pd.Timestamp(start_date)].reset_index(drop=True)
    return rates


def decimal_year_to_month_end(x: float) -> pd.Timestamp | pd.NaT:
    """
    Convert Shiller's decimal-year monthly date representation to a month-end Timestamp.

    Examples:
    1968.01 -> 1968-01-31
    1968.02 -> 1968-02-29
    """
    try:
        if pd.isna(x):
            return pd.NaT
        value = Decimal(str(x))
        year = int(value)
        month = int((value - Decimal(year)) * 100)
        if month < 1 or month > 12:
            return pd.NaT
        return pd.Timestamp(year=year, month=month, day=1) + pd.offsets.MonthEnd(0)
    except (InvalidOperation, ValueError, TypeError):
        return pd.NaT


def locate_shiller_sheet(xls: pd.ExcelFile) -> tuple[str, int]:
    required = {"Date", "P", "D"}
    for sheet_name in xls.sheet_names:
        raw = pd.read_excel(xls, sheet_name=sheet_name, header=None)
        for i in range(min(50, len(raw))):
            row_vals = {str(v).strip() for v in raw.iloc[i].tolist()}
            if required.issubset(row_vals):
                return sheet_name, i
    raise RuntimeError("Could not locate the data header row in the Shiller XLS file.")


def download_shiller_dividends(start_date: str) -> pd.DataFrame:
    """
    Download Shiller's monthly data and extract:
    - P = price
    - D = dividends
    Then compute dividend yield proxy as D / P.

    We keep this at monthly frequency and later map it onto daily rows by month.
    """
    content = download_url_content(SHILLER_XLS_URLS, timeout=SHILLER_TIMEOUT_SECONDS)
    xls = pd.ExcelFile(io.BytesIO(content), engine="xlrd")
    sheet_name, header_row = locate_shiller_sheet(xls)
    sh = pd.read_excel(xls, sheet_name=sheet_name, header=header_row)

    required = ["Date", "P", "D"]
    missing = [c for c in required if c not in sh.columns]
    if missing:
        raise RuntimeError(f"Missing expected Shiller columns: {missing}")

    sh = sh[["Date", "P", "D"]].copy()
    sh["Date"] = pd.to_numeric(sh["Date"], errors="coerce")
    sh["P"] = pd.to_numeric(sh["P"], errors="coerce")
    sh["D"] = pd.to_numeric(sh["D"], errors="coerce")

    # Keep rows with price data even if the latest dividend observations have
    # not been populated yet in the source workbook.
    sh = sh.dropna(subset=["Date", "P"])

    sh["month_end"] = sh["Date"].apply(decimal_year_to_month_end)
    sh = sh.dropna(subset=["month_end"])

    sh = sh.rename(
        columns={
            "P": "sp500_price_monthly_shiller",
            "D": "sp500_dividend_monthly",
        }
    )

    sh["sp500_dividend_yield_monthly"] = sh["sp500_dividend_monthly"] / sh[
        "sp500_price_monthly_shiller"
    ]

    sh = sh[
        [
            "month_end",
            "sp500_price_monthly_shiller",
            "sp500_dividend_monthly",
            "sp500_dividend_yield_monthly",
        ]
    ].copy()

    sh = (
        sh[sh["month_end"] >= pd.Timestamp(start_date)]
        .sort_values("month_end")
        .drop_duplicates(subset=["month_end"], keep="last")
        .reset_index(drop=True)
    )
    return sh


def build_daily_panel(
    gold: pd.DataFrame,
    spx: pd.DataFrame,
    rates: pd.DataFrame,
    div_monthly: pd.DataFrame,
) -> pd.DataFrame:
    """
    Merge all daily series onto a business-day calendar and attach the
    monthly dividend data by month.
    """
    panel_start = max(
        pd.Timestamp(START_DATE),
        gold["date"].min(),
        spx["date"].min(),
    )
    panel_end = max(
        gold["date"].max(),
        spx["date"].max(),
        rates["date"].max(),
    )

    daily = pd.DataFrame({"date": pd.date_range(panel_start, panel_end, freq="B")})
    daily = daily.merge(spx, on="date", how="left")
    daily = daily.merge(gold, on="date", how="left")
    daily = daily.merge(rates, on="date", how="left")
    daily["fed_funds_rate"] = daily["fed_funds_rate"].ffill()

    # Attach monthly dividend data to each daily row through month-end key.
    daily["month_end"] = daily["date"] + pd.offsets.MonthEnd(0)
    daily = pd.merge(daily, div_monthly, on="month_end", how="left")

    monthly_cols = [
        "sp500_price_monthly_shiller",
        "sp500_dividend_monthly",
        "sp500_dividend_yield_monthly",
    ]
    daily[monthly_cols] = daily.groupby("month_end")[monthly_cols].ffill().bfill()

    ordered_columns = [
        "date",
        "sp500_close",
        "gold_close_usd_pm",
        "fed_funds_rate",
        "month_end",
        "sp500_price_monthly_shiller",
        "sp500_dividend_monthly",
        "sp500_dividend_yield_monthly",
    ]

    return daily[ordered_columns].reset_index(drop=True)


def main() -> None:
    print("Downloading gold...")
    gold = download_gold_lbma_pm(START_DATE)

    print("Downloading S&P 500...")
    spx = download_sp500_close(START_DATE)

    print("Downloading federal funds rate...")
    rates = download_fed_funds_rate(START_DATE)

    print("Downloading Shiller monthly dividends...")
    div_monthly = download_shiller_dividends(START_DATE)

    print("Building final panel...")
    daily = build_daily_panel(gold, spx, rates, div_monthly)

    # Save outputs
    daily.to_csv("market_panel_daily.csv", index=False)
    div_monthly.to_csv("sp500_dividend_monthly.csv", index=False)

    latest_daily_month = daily["month_end"].max()
    latest_dividend_month = div_monthly.loc[
        div_monthly["sp500_dividend_monthly"].notna(), "month_end"
    ].max()

    print()
    print("Done.")
    print(f"Rows in daily panel: {len(daily):,}")
    print(f"Rows in monthly dividend file: {len(div_monthly):,}")
    print("Wrote:")
    print("  - market_panel_daily.csv")
    print("  - sp500_dividend_monthly.csv")
    if pd.notna(latest_dividend_month) and latest_dividend_month < latest_daily_month:
        print(
            "  - Warning: dividend data is only available through "
            f"{latest_dividend_month.date()}, so later dividend fields remain blank."
        )
    print()
    print("Columns in market_panel_daily.csv:")
    for c in daily.columns:
        print(f"  - {c}")


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        print(f"ERROR: {e}", file=sys.stderr)
        raise
