# Market Carry Return Explorer

## What This Project Is

This repository is a self-contained market analysis tool focused on one question:

> If you buy gold or the S&P 500 on a chosen date, hold for a chosen number of years, reinvest using the project’s carry/dividend assumptions, and then sell on the first available datapoint at or after the target end date, what profit do you get?

The current app is designed for **very long-horizon analysis**. Its default dataset is a **monthly long-run panel from 1871 through the latest available month**.

The project has two parts:

- a data-building pipeline that creates the market panel from free public sources
- an Elm browser app that lets you explore rolling holding-period outcomes

The app is intentionally packaged as a static artifact:

- the CSV is inlined into `index.html`
- the Elm app is compiled to `main.js`
- opening the page is enough to use the tool


## Publishing On GitHub Pages

This project can be published as a **project GitHub Pages site** without adding a build step.

Why this works:

- `index.html` is already at the repository root
- `main.js` is loaded with a relative path
- the data is already embedded into `index.html`

Recommended steps:

1. Initialize Git in the project folder if you have not done it yet:

   ```bash
   git init
   git branch -M main
   git add .
   git commit -m "Initial commit"
   ```

2. Create an empty repository on GitHub.

3. Add the GitHub repository as your remote and push:

   ```bash
   git remote add origin git@github.com:YOUR_USERNAME/YOUR_REPO.git
   git push -u origin main
   ```

4. In GitHub, open:
   `Settings` -> `Pages`

5. Under `Build and deployment`:

- set `Source` to `Deploy from a branch`
- choose branch `main`
- choose folder `/(root)`
- click `Save`

Your site will then be published at:

- `https://YOUR_USERNAME.github.io/YOUR_REPO/`

If you want the site at the root URL without the repository name in the path, the repository itself must be named:

- `YOUR_USERNAME.github.io`


## What The App Does

The app compares two hypothetical strategies:

- **Gold**
- **S&P 500**

For every eligible buy date in the dataset, it computes the profit from:

- buying on the selected start date or the first available datapoint after it
- holding for a selected number of **calendar years**
- reinvesting according to the project’s assumptions during the holding period
- selling on the first available datapoint on or after the target sell date

It then shows:

- a line chart of rolling expected returns
- a summary of how many windows were analyzed
- average and median profits
- best and worst windows
- the share of windows with positive profit
- how often gold beat the S&P 500 and vice versa


## What The Results Mean

All return numbers shown in the app are expressed as **profit per 1.0 unit of starting capital**.

Examples:

- a displayed return of `+0.50` means a profit of 0.50 on 1.0 invested, so final wealth is 1.50
- a displayed return of `+4.00` means a profit of 4.00 on 1.0 invested, so final wealth is 5.00
- a displayed return of `-0.20` means a loss of 0.20 on 1.0 invested, so final wealth is 0.80

This means you can scale any result to real capital easily:

- if the app shows `+3.2`, then investing `10,000` implies an ending profit of roughly `32,000`
- if the app shows `-0.1`, then investing `10,000` implies a loss of roughly `1,000`

The chart and the summary are **rolling-window statistics**, not single start-to-finish lifetime returns unless your chosen inputs happen to produce only one window.


## How The App Interprets Your Inputs

### Simulation Start Date

The app begins on the **first imported market row on or after** the date you enter.

This matters because:

- the dataset is monthly in the long-run version
- not every calendar day exists in the file
- the actual first simulated buy date may be later than the exact date you typed

### Holding Period

The holding period is interpreted as **calendar years**, not as a number of rows.

For each buy date:

- the app computes `buy date + N years`
- it finds the first market datapoint on or after that target date
- that datapoint becomes the sell date

This is important because the project used to have a row-count interpretation of duration, and that is no longer the contract.


## Current Long-Run Dataset

The app currently uses:

- `market_panel_monthly_longrun.csv`

This dataset is inlined into `index.html`, so the page always uses the exact CSV currently embedded there.

The long-run monthly file currently covers:

- **start:** `1871-01-31`
- **end:** latest available month in the generated file

The latest rows are kept in the analysis even when Shiller price data arrives before Shiller dividend data. In that case, the last known dividend amount is carried forward and dividend yield is recomputed using the latest available price. This is done so the final sell date can reach the latest datapoint instead of stopping at an earlier month.


## Return Assumptions Used By The App

### Gold

Gold uses:

- the observed gold price in the dataset
- a gold carry assumption based on a fraction of the federal funds rate

The annual gold carry rate is:

- `0.001 * fed_funds_rate`

That annual rate is normalized to a daily rate and applied over the actual time interval between observations.

Conceptually:

- the stack earns a small cash return tied to the short rate
- that cash is used to buy more gold
- the additional gold remains in the stack until sale

### S&P 500

The S&P 500 uses:

- the observed S&P 500 price in the dataset
- a fixed annual add-on of `0.1%`
- the monthly dividend yield from the dataset

The annual S&P carry/dividend rate is:

- `0.001 + sp500_dividend_yield_monthly`

That annual rate is normalized to a daily rate and applied over the actual time interval between observations.

Conceptually:

- the stack earns dividends plus the additional 0.1% annual add-on
- that cash is used to buy more S&P 500 exposure
- the additional exposure remains in the stack until sale

### Monthly Data And Daily Normalization

The long-run file is monthly, but the carry logic is still defined in daily terms.

That means:

- the daily carry/dividend rate is computed first
- then it is compounded over the actual number of calendar days between one monthly row and the next

So a month with 31 days compounds slightly more than a month with 30 days, and February compounds less.


## What The Summary Section Means

### Compared Windows

The number of buy dates that produced a valid sell date for the chosen start date and holding period.

### Average Gold - S&P Spread

The average of:

- gold profit minus S&P 500 profit

Positive means gold outperformed on average across the displayed windows. Negative means the S&P 500 outperformed on average.

### Gold Outperformed

How many windows had:

- gold profit greater than S&P 500 profit

### S&P Outperformed

How many windows had:

- S&P 500 profit greater than gold profit

### Tied Windows

How many windows ended with the same profit for both assets.

### Per-Asset Summary Cards

Each asset card shows:

- **Average return**: arithmetic mean of all displayed rolling-window profits
- **Median return**: middle outcome after sorting all displayed rolling-window profits
- **Positive windows**: share of windows with profit above zero
- **Best window**: highest profit and the buy date that produced it
- **Worst window**: lowest profit and the buy date that produced it


## Files In This Repository

### Files You Are Most Likely To Use

- `README.md`
  - this document
- `index.html`
  - the page that contains the inlined dataset and boots the app
- `main.js`
  - the compiled Elm application used by the browser
- `src/Main.elm`
  - the source for the browser app
- `build-longrun-data.py`
  - the main long-run data builder for the current app
- `market_panel_monthly_longrun.csv`
  - the current long-run monthly dataset used by the app

### Legacy / Reference Daily Files

- `download-data.py`
  - builds a daily post-1968 panel
- `market_panel_daily.csv`
  - daily panel output from the daily builder
- `sp500_dividend_monthly.csv`
  - monthly dividend support file produced by the daily builder

These daily files are still useful as reference material, but the **current app is wired to the long-run monthly dataset**, not the daily one.


## Data Sources Used By The Long-Run Builder

The long-run builder uses only free/public data.

### S&P 500 / Equity Series

Source:

- Robert Shiller’s long-run dataset

Used fields:

- monthly price
- monthly dividends
- CPI
- long rate (`Rate GS10`) used as a pre-FEDFUNDS proxy

### Gold

Two regimes are combined:

- **pre-1934:** official gold price fixed at `20.67`
- **1934 through 1967:** official gold price fixed at `35.00`
- **1968 onward:** LBMA Gold Price USD PM collapsed to month-end

This is deliberate. There is no single free continuous market gold series back to the 1800s that is directly comparable to modern floating gold prices, so the project uses a regime-aware stitched series.

### Short Rate / Carry Proxy

Two regimes are combined:

- **1954 onward:** monthly `FEDFUNDS`
- **before 1954:** Shiller `Rate GS10` used as a proxy

The resulting dataset includes a `fed_funds_rate_source` column so you can see which source provided each row’s rate.


## Long-Run Dataset Columns

`market_panel_monthly_longrun.csv` contains:

- `date`
  - analysis date for the row
  - month-end in the current long-run file
- `sp500_close`
  - S&P 500 level used as the buy/sell price in the app
- `gold_close_usd_pm`
  - gold price used as the buy/sell price in the app
- `fed_funds_rate`
  - short-rate input used for carry normalization
- `fed_funds_rate_source`
  - where the rate came from for that row
- `gold_price_source`
  - whether gold is using the pre-1934 official price, the 1934-1967 official price, or post-1968 LBMA market gold
- `month_end`
  - month-end key
  - in the long-run file this is the same as `date`
- `sp500_price_monthly_shiller`
  - Shiller’s monthly S&P price column
- `sp500_dividend_monthly`
  - monthly dividend input
- `sp500_dividend_yield_monthly`
  - monthly dividend divided by monthly S&P price
- `cpi`
  - CPI from Shiller
  - included for future real-return analysis
- `rate_gs10_shiller`
  - long-rate proxy from Shiller
  - mainly useful for inspection and historical context


## Daily Dataset Columns

`market_panel_daily.csv` contains:

- `date`
- `sp500_close`
- `gold_close_usd_pm`
- `fed_funds_rate`
- `month_end`
- `sp500_price_monthly_shiller`
- `sp500_dividend_monthly`
- `sp500_dividend_yield_monthly`

This file is a post-1968 daily panel. It is not the active dataset for the app at the moment.


## How To Use The App

### Fastest Way

1. Open `index.html` in a browser.
2. Choose a start date.
3. Choose a holding period in years.
4. Read the chart and the aggregate summary.

Because the dataset is already inlined into the page, no separate backend is required.

### Alternative Local Server Workflow

If you prefer serving files over HTTP:

1. Run `python3 -m http.server 8000`
2. Open `http://localhost:8000`

This is optional, but some people prefer it over opening a file directly.


## How To Refresh The Long-Run Data

If you want the app to use the newest available long-run monthly data:

1. Run:

```bash
./venv/bin/python build-longrun-data.py
```

2. Reload the page.

That script will:

- download the long-run free public sources
- rebuild `market_panel_monthly_longrun.csv`
- inline the new CSV into `index.html`

After that, the app will use the new data automatically.


## How To Refresh The Daily Data

If you also want the post-1968 daily reference dataset:

1. Run:

```bash
./venv/bin/python download-data.py
```

That script will rebuild:

- `market_panel_daily.csv`
- `sp500_dividend_monthly.csv`

This does **not** switch the app back to daily mode by itself. It only refreshes the daily files.


## How To Rebuild The Elm App

If you change the Elm source, rebuild the browser bundle with:

```bash
elm make src/Main.elm --output=main.js
```

After that, reload `index.html`.


## Typical Analysis Workflows

### Generational / Multi-Decade Analysis

Use the current long-run monthly dataset.

Typical settings:

- early start dates such as the late 1800s, early 1900s, or postwar period
- holding periods such as 20, 30, 40, 50, or more years

This is what the app is currently optimized for.

### Post-1968 Daily Exploration

Use the daily files if you want:

- denser post-1968 coverage
- daily datapoints
- a closer view of modern market regimes

That workflow currently requires rewiring the app if you want the browser UI to use the daily file instead of the long-run monthly one.


## Important Interpretation Notes

### Rolling Summary Is Not The Same As One Full-History Trade

If you set:

- a start date
- and a duration

the app does **not** only compute one buy-and-hold trade unless only one eligible window exists.

Instead, it computes every eligible rolling window from the chosen start date forward.

So:

- a chart average is the average of many buy dates
- a full-history endpoint comparison is only one specific window

These are different questions and can produce very different impressions.

### Pre-1968 Gold Is A Regime-Aware Proxy

Before the floating market gold era, the gold series is not a continuously traded modern market price. It is a stitched historical regime series built to allow very long-run analysis.

This means:

- it is useful for long-horizon comparative analysis
- but it should not be treated as identical to a modern continuously floating spot gold market

### Pre-1954 Carry Uses A Proxy

Before monthly FEDFUNDS begins, the project uses Shiller’s `Rate GS10` as a proxy for the rate input.

This keeps the long sample analyzable, but it is still an approximation.

### Latest Dividend Data Can Lag Price Data

The Shiller workbook may publish the latest price rows before it publishes the latest dividend rows.

To avoid dropping the newest market months:

- the builder carries forward the most recent known dividend amount
- then recalculates dividend yield using the new month’s price

This keeps the final datapoints available for analysis, but it also means the latest few months may use carried-forward dividends.

### The App Uses Nominal USD Returns

The current app does **not** yet convert the displayed return series into real, inflation-adjusted returns.

`cpi` is included in the long-run dataset so that real-return analysis can be added later.


## What The Project Currently Optimizes For

The current setup is best for:

- comparing gold and S&P 500 over long horizons
- exploring rolling multi-decade outcomes
- seeing how often one asset outperformed the other
- studying results under a consistent reinvestment/carry framework
- doing this with free data only

It is less optimized for:

- intraday or high-frequency work
- exact historical total return replication from paid institutional datasets
- fully regime-perfect premodern gold market reconstruction


## Recommended Workflow

If your main goal is long-horizon comparison:

1. Refresh the long-run data with `./venv/bin/python build-longrun-data.py`
2. Rebuild Elm if you changed the app with `elm make src/Main.elm --output=main.js`
3. Open `index.html`
4. Choose a start date and holding period
5. Use the chart to inspect rolling outcomes
6. Use the aggregate summary to understand average, median, best, worst, and win-rate behavior


## Current State Of The Repository

At the moment:

- the browser app is wired to the long-run monthly panel
- the long-run dataset is embedded directly into `index.html`
- the latest sell date can reach the latest datapoint available in the generated CSV
- the app accepts a start date and a duration in calendar years
- the current long-run build uses only free/public sources
