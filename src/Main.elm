module Main exposing (main)

import Array exposing (Array)
import Browser
import Chart as C
import Chart.Attributes as CA
import Dict exposing (Dict)
import Html exposing (Html, div, h1, input, p, span, text)
import Html.Attributes as HA exposing (step, style, type_, value)
import Html.Events exposing (onInput)
import List
import String


type alias Flags =
    { marketPanelCsv : String
    }


type alias CalendarDate =
    { year : Int
    , month : Int
    , day : Int
    }


type alias MarketRow =
    { date : CalendarDate
    , dateKey : Int
    , isoDate : String
    , sp500Close : Float
    , goldCloseUsdPm : Float
    , fedFundsRate : Float
    , sp500DividendYieldMonthly : Float
    }


type alias MarketData =
    { rows : Array MarketRow
    , rowIndexByDate : Dict Int Int
    , goldCarryPrefixes : Array Float
    , sp500CarryPrefixes : Array Float
    , sourceRowCount : Int
    , skippedRowCount : Int
    }


type alias ExpectedReturnPoint =
    { buyDate : CalendarDate
    , sellDate : CalendarDate
    , durationYears : Int
    , goldExpectedReturn : Float
    , sp500ExpectedReturn : Float
    }


type alias ExpectedReturnChartPoint =
    { index : Float
    , goldReturn : Float
    , sp500Return : Float
    }


type alias ReturnExtreme =
    { buyDate : CalendarDate
    , value : Float
    }


type alias AssetReturnSummary =
    { averageReturn : Float
    , medianReturn : Float
    , best : ReturnExtreme
    , worst : ReturnExtreme
    , positiveRate : Float
    }


type alias ChartSummary =
    { comparedWindows : Int
    , goldOutperformCount : Int
    , sp500OutperformCount : Int
    , tiedCount : Int
    , averageSpread : Float
    , gold : AssetReturnSummary
    , sp500 : AssetReturnSummary
    }


type alias Model =
    { dataState : DataState
    , startDateInput : String
    , durationInput : String
    , expectedReturns : Array ExpectedReturnPoint
    , statusMessage : Maybe String
    }


type DataState
    = DataReady MarketData
    | DataError String


type alias RequiredColumnIndices =
    { date : Int
    , sp500Close : Int
    , goldCloseUsdPm : Int
    , fedFundsRate : Int
    , sp500DividendYieldMonthly : Int
    }


type Msg
    = StartDateChanged String
    | DurationChanged String


main : Program Flags Model Msg
main =
    Browser.element
        { init = init
        , update = update
        , view = view
        , subscriptions = \_ -> Sub.none
        }


init : Flags -> ( Model, Cmd Msg )
init flags =
    case parseMarketData flags.marketPanelCsv of
        Ok marketData ->
            let
                defaultStartDate =
                    firstMarketDate marketData
                        |> Maybe.withDefault { year = 1970, month = 1, day = 1 }

                defaultDuration =
                    defaultDurationYears marketData

                baseModel =
                    { dataState = DataReady marketData
                    , startDateInput = formatDate defaultStartDate
                    , durationInput = String.fromInt defaultDuration
                    , expectedReturns = Array.empty
                    , statusMessage = Nothing
                    }
            in
            ( recalculateModel baseModel, Cmd.none )

        Err errorMessage ->
            ( { dataState = DataError errorMessage
              , startDateInput = ""
              , durationInput = "30"
              , expectedReturns = Array.empty
              , statusMessage = Just errorMessage
              }
            , Cmd.none
            )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        StartDateChanged newDate ->
            ( recalculateModel { model | startDateInput = newDate }, Cmd.none )

        DurationChanged newDuration ->
            ( recalculateModel { model | durationInput = newDuration }, Cmd.none )


view : Model -> Html Msg
view model =
    div
        [ style "min-height" "100vh"
        , style "display" "flex"
        , style "align-items" "center"
        , style "justify-content" "center"
        , style "background" "linear-gradient(180deg, #f7f4ec 0%, #ece7db 100%)"
        , style "padding" "24px"
        , style "box-sizing" "border-box"
        ]
        [ case model.dataState of
            DataReady marketData ->
                viewLoadedState model marketData

            DataError errorMessage ->
                viewErrorState errorMessage
        ]


viewLoadedState : Model -> MarketData -> Html Msg
viewLoadedState model marketData =
    let
        importedRowCount =
            Array.length marketData.rows

        firstDateLabel =
            firstMarketDate marketData
                |> Maybe.map formatDate
                |> Maybe.withDefault "n/a"

        lastDateLabel =
            lastMarketDate marketData
                |> Maybe.map formatDate
                |> Maybe.withDefault "n/a"

        expectedReturnCount =
            Array.length model.expectedReturns

        chartPoints =
            downsampleExpectedReturns 1400 model.expectedReturns

        ( chartLow, chartHigh ) =
            expectedReturnDomain model.expectedReturns

        chartSummary =
            summarizeExpectedReturns model.expectedReturns

        firstSimulation =
            Array.get 0 model.expectedReturns

        lastSimulation =
            lastArrayItem model.expectedReturns
    in
    div
        [ style "width" "min(1420px, 100%)"
        , style "background" "rgba(255,255,255,0.88)"
        , style "border" "1px solid #d8d1c0"
        , style "border-radius" "24px"
        , style "box-shadow" "0 18px 50px rgba(79, 59, 36, 0.12)"
        , style "padding" "32px"
        , style "font-family" "\"Avenir Next\", \"Century Gothic\", sans-serif"
        ]
        [ h1
            [ style "margin" "0 0 8px 0"
            , style "font-size" "30px"
            , style "font-weight" "600"
            , style "color" "#2f2419"
            ]
            [ text "Market Carry Return Explorer" ]
        , p
            [ style "margin" "0 0 22px 0"
            , style "color" "#675b4d"
            , style "font-size" "15px"
            , style "line-height" "1.6"
            ]
            [ text "The CSV is inlined in index.html, parsed inside Elm, and converted into a long-run market dataset optimized for date lookup plus rolling carry/dividend simulations." ]
        , maybeStatusBanner model.statusMessage
        , div
            [ style "display" "grid"
            , style "grid-template-columns" "repeat(auto-fit, minmax(180px, 1fr))"
            , style "gap" "14px"
            , style "margin-bottom" "22px"
            ]
            [ summaryTile "Valid rows" (String.fromInt importedRowCount)
            , summaryTile "Skipped rows" (String.fromInt marketData.skippedRowCount)
            , summaryTile "First valid date" firstDateLabel
            , summaryTile "Last valid date" lastDateLabel
            ]
        , div
            [ style "display" "grid"
            , style "grid-template-columns" "repeat(auto-fit, minmax(240px, 1fr))"
            , style "gap" "18px"
            , style "margin-bottom" "22px"
            ]
            [ controlCard
                "Simulation start date"
                "The simulation begins on the first imported market row on or after this date."
                [ input
                    [ type_ "date"
                    , value model.startDateInput
                    , onInput StartDateChanged
                    , style "width" "100%"
                    , style "padding" "12px 14px"
                    , style "border-radius" "14px"
                    , style "border" "1px solid #d8d1c0"
                    , style "font-size" "15px"
                    , style "box-sizing" "border-box"
                    ]
                    []
                ]
            , controlCard
                "Holding period (years)"
                "Duration is measured in calendar years. For each buy date, the sell row is the first imported market row on or after buy date + holding period."
                [ input
                    [ type_ "number"
                    , HA.min "1"
                    , step "1"
                    , value model.durationInput
                    , onInput DurationChanged
                    , style "width" "100%"
                    , style "padding" "12px 14px"
                    , style "border-radius" "14px"
                    , style "border" "1px solid #d8d1c0"
                    , style "font-size" "15px"
                    , style "box-sizing" "border-box"
                    ]
                    []
                ]
            ]
        , if expectedReturnCount == 0 then
            emptySimulationState

          else
            div []
                [ div
                    [ style "display" "grid"
                    , style "grid-template-columns" "repeat(auto-fit, minmax(180px, 1fr))"
                    , style "gap" "14px"
                    , style "margin-bottom" "22px"
                    ]
                    [ summaryTile "Buy dates simulated" (String.fromInt expectedReturnCount)
                    , summaryTile "First buy date" (firstSimulation |> Maybe.map (.buyDate >> formatDate) |> Maybe.withDefault "n/a")
                    , summaryTile "Last buy date" (lastSimulation |> Maybe.map (.buyDate >> formatDate) |> Maybe.withDefault "n/a")
                    , summaryTile "Last sell date" (lastSimulation |> Maybe.map (.sellDate >> formatDate) |> Maybe.withDefault "n/a")
                    ]
                , p
                    [ style "margin" "0 0 18px 0"
                    , style "color" "#4d4032"
                    , style "font-size" "14px"
                    , style "line-height" "1.6"
                    ]
                    [ text "Each value below is profit per 1.0 unit of starting capital. Multiply the reported number by actual capital to convert it into an absolute cash profit." ]
                , case chartSummary of
                    Just summary ->
                        aggregateSummaryView summary

                    Nothing ->
                        text ""
                , legendView
                , expectedReturnChart model.expectedReturns chartPoints chartLow chartHigh
                ]
        ]


viewErrorState : String -> Html Msg
viewErrorState errorMessage =
    div
        [ style "width" "min(720px, 100%)"
        , style "background" "rgba(255,255,255,0.92)"
        , style "border" "1px solid #d8d1c0"
        , style "border-radius" "24px"
        , style "box-shadow" "0 18px 50px rgba(79, 59, 36, 0.12)"
        , style "padding" "32px"
        , style "font-family" "\"Avenir Next\", \"Century Gothic\", sans-serif"
        ]
        [ h1
            [ style "margin" "0 0 10px 0"
            , style "font-size" "30px"
            , style "font-weight" "600"
            , style "color" "#2f2419"
            ]
            [ text "Market Carry Return Explorer" ]
        , p
            [ style "margin" "0 0 16px 0"
            , style "color" "#675b4d"
            , style "font-size" "15px"
            ]
            [ text "The app could not build a valid market dataset from the inlined CSV." ]
        , maybeStatusBanner (Just errorMessage)
        ]


controlCard : String -> String -> List (Html Msg) -> Html Msg
controlCard title description body =
    div
        [ style "background" "#faf7f1"
        , style "border" "1px solid #e3dccd"
        , style "border-radius" "18px"
        , style "padding" "18px"
        , style "display" "grid"
        , style "gap" "10px"
        ]
        ([ div
            [ style "font-size" "15px"
            , style "font-weight" "600"
            , style "color" "#3f3124"
            ]
            [ text title ]
         , p
            [ style "margin" "0"
            , style "font-size" "13px"
            , style "line-height" "1.5"
            , style "color" "#6d5f50"
            ]
            [ text description ]
         ]
            ++ body
        )


summaryTile : String -> String -> Html Msg
summaryTile labelText valueText =
    div
        [ style "background" "#faf7f1"
        , style "border" "1px solid #e3dccd"
        , style "border-radius" "18px"
        , style "padding" "16px"
        , style "display" "grid"
        , style "gap" "6px"
        ]
        [ div
            [ style "font-size" "12px"
            , style "font-weight" "600"
            , style "letter-spacing" "0.06em"
            , style "text-transform" "uppercase"
            , style "color" "#8b7a67"
            ]
            [ text labelText ]
        , div
            [ style "font-size" "18px"
            , style "font-weight" "600"
            , style "color" "#31261d"
            ]
            [ text valueText ]
        ]


maybeStatusBanner : Maybe String -> Html Msg
maybeStatusBanner maybeMessage =
    case maybeMessage of
        Nothing ->
            text ""

        Just messageText ->
            div
                [ style "margin-bottom" "18px"
                , style "padding" "14px 16px"
                , style "border-radius" "16px"
                , style "background" "#fff4de"
                , style "border" "1px solid #efcf97"
                , style "color" "#5b461d"
                , style "font-size" "14px"
                , style "line-height" "1.6"
                ]
                [ text messageText ]


emptySimulationState : Html Msg
emptySimulationState =
    div
        [ style "padding" "24px"
        , style "border-radius" "18px"
        , style "background" "#faf7f1"
        , style "border" "1px solid #e3dccd"
        , style "color" "#5b4d40"
        , style "font-size" "15px"
        , style "line-height" "1.6"
        ]
        [ text "No simulation points are available for the current start date and duration. Reduce the duration or choose an earlier start date." ]


legendView : Html Msg
legendView =
    div
        [ style "display" "flex"
        , style "flex-wrap" "wrap"
        , style "gap" "16px"
        , style "margin-bottom" "16px"
        ]
        [ legendItem "#c77d36" "Gold expected return"
        , legendItem "#1f3c88" "S&P 500 expected return"
        ]


legendItem : String -> String -> Html Msg
legendItem colorCode labelText =
    div
        [ style "display" "flex"
        , style "align-items" "center"
        , style "gap" "8px"
        , style "font-size" "14px"
        , style "color" "#4d4032"
        ]
        [ span
            [ style "display" "inline-block"
            , style "width" "12px"
            , style "height" "12px"
            , style "border-radius" "999px"
            , style "background" colorCode
            ]
            []
        , text labelText
        ]


expectedReturnChart : Array ExpectedReturnPoint -> List ExpectedReturnChartPoint -> Float -> Float -> Html Msg
expectedReturnChart expectedReturns chartPoints domainLow domainHigh =
    let
        xHigh =
            toFloat (Basics.max 1 (Array.length expectedReturns - 1))
    in
    div
        [ style "display" "grid"
        , style "gap" "14px"
        ]
        [ p
            [ style "margin" "0"
            , style "color" "#5f5143"
            , style "font-size" "14px"
            , style "line-height" "1.6"
            ]
            [ text "X-axis: buy date. Y-axis: profit per 1.0 unit of initial capital after the selected holding period, including the reinvestment assumptions used in the simulation." ]
        , div
            [ style "display" "flex"
            , style "justify-content" "center"
            ]
            [ div
                [ style "width" "100%"
                , style "max-width" "1320px"
                , style "background" "#faf7f1"
                , style "border" "1px solid #e3dccd"
                , style "border-radius" "20px"
                , style "padding" "18px"
                , style "box-sizing" "border-box"
                ]
                [ C.chart
                    [ CA.width 1280
                    , CA.height 520
                    , CA.margin { top = 20, bottom = 56, left = 88, right = 28 }
                    , CA.range
                        [ CA.lowest 0 CA.exactly
                        , CA.highest xHigh CA.exactly
                        ]
                    , CA.domain
                        [ CA.lowest domainLow CA.exactly
                        , CA.highest domainHigh CA.exactly
                        ]
                    , CA.htmlAttrs [ HA.style "width" "100%" ]
                    ]
                    [ C.grid [ CA.color "#e0d6c8" ]
                    , C.xTicks
                        [ CA.amount 8
                        , CA.ints
                        , CA.color "#d0c1ac"
                        ]
                    , C.yTicks
                        [ CA.amount 6
                        , CA.color "#d0c1ac"
                        ]
                    , C.xLabels
                        [ CA.amount 8
                        , CA.ints
                        , CA.color "#5d4f42"
                        , CA.fontSize 13
                        , CA.format (chartDateLabel expectedReturns)
                        ]
                    , C.yLabels
                        [ CA.amount 6
                        , CA.color "#5d4f42"
                        , CA.fontSize 13
                        , CA.format (formatSignedDecimal 3)
                        ]
                    , C.xAxis
                        [ CA.color "#bcae99"
                        , CA.noArrow
                        ]
                    , C.yAxis
                        [ CA.color "#bcae99"
                        , CA.noArrow
                        ]
                    , C.series .index
                        [ C.interpolated .goldReturn
                            [ CA.color "#c77d36"
                            , CA.width 4
                            ]
                            [ CA.size 0 ]
                        ]
                        chartPoints
                    , C.series .index
                        [ C.interpolated .sp500Return
                            [ CA.color "#1f3c88"
                            , CA.width 4
                            ]
                            [ CA.size 0 ]
                        ]
                        chartPoints
                    ]
                ]
            ]
        ]


aggregateSummaryView : ChartSummary -> Html Msg
aggregateSummaryView summary =
    div
        [ style "display" "grid"
        , style "gap" "18px"
        , style "margin" "0 0 22px 0"
        ]
        [ div
            [ style "display" "grid"
            , style "gap" "6px"
            ]
            [ div
                [ style "font-size" "18px"
                , style "font-weight" "600"
                , style "color" "#31261d"
                ]
                [ text "Aggregate Summary" ]
            , p
                [ style "margin" "0"
                , style "font-size" "14px"
                , style "line-height" "1.6"
                , style "color" "#5f5143"
                ]
                [ text "These metrics are computed from the same expected-return points shown in the chart for the current start date and holding period." ]
            ]
        , div
            [ style "display" "grid"
            , style "grid-template-columns" "repeat(auto-fit, minmax(190px, 1fr))"
            , style "gap" "14px"
            ]
            [ summaryTile "Compared windows" (String.fromInt summary.comparedWindows)
            , summaryTile "Average gold - S&P spread" (formatSignedDecimal 3 summary.averageSpread)
            , summaryTile "Gold outperformed" (String.fromInt summary.goldOutperformCount ++ " windows")
            , summaryTile "S&P outperformed" (String.fromInt summary.sp500OutperformCount ++ " windows")
            , summaryTile "Tied windows" (String.fromInt summary.tiedCount)
            ]
        , div
            [ style "display" "grid"
            , style "grid-template-columns" "repeat(auto-fit, minmax(300px, 1fr))"
            , style "gap" "18px"
            ]
            [ assetSummaryCard "Gold" "#c77d36" summary.gold
            , assetSummaryCard "S&P 500" "#1f3c88" summary.sp500
            ]
        ]


assetSummaryCard : String -> String -> AssetReturnSummary -> Html Msg
assetSummaryCard assetName accentColor summary =
    div
        [ style "background" "#faf7f1"
        , style "border" ("1px solid " ++ accentColor)
        , style "border-radius" "18px"
        , style "padding" "18px"
        , style "display" "grid"
        , style "gap" "10px"
        ]
        [ div
            [ style "font-size" "18px"
            , style "font-weight" "600"
            , style "color" "#31261d"
            ]
            [ text assetName ]
        , summaryMetricRow "Average return" (formatSignedDecimal 3 summary.averageReturn)
        , summaryMetricRow "Median return" (formatSignedDecimal 3 summary.medianReturn)
        , summaryMetricRow "Positive windows" (formatPercent summary.positiveRate)
        , summaryMetricRow "Best window" (formatSignedDecimal 3 summary.best.value ++ " on " ++ formatDate summary.best.buyDate)
        , summaryMetricRow "Worst window" (formatSignedDecimal 3 summary.worst.value ++ " on " ++ formatDate summary.worst.buyDate)
        ]


summaryMetricRow : String -> String -> Html Msg
summaryMetricRow labelText valueText =
    div
        [ style "display" "flex"
        , style "justify-content" "space-between"
        , style "align-items" "baseline"
        , style "gap" "14px"
        , style "padding" "10px 0"
        , style "border-top" "1px solid #e8ddcf"
        ]
        [ div
            [ style "font-size" "14px"
            , style "color" "#6a5d4f"
            ]
            [ text labelText ]
        , div
            [ style "font-size" "15px"
            , style "font-weight" "600"
            , style "color" "#32271e"
            , style "text-align" "right"
            ]
            [ text valueText ]
        ]


recalculateModel : Model -> Model
recalculateModel model =
    case model.dataState of
        DataError _ ->
            { model
                | expectedReturns = Array.empty
            }

        DataReady marketData ->
            case ( parseIsoDate model.startDateInput, String.toInt (String.trim model.durationInput) ) of
                ( Nothing, _ ) ->
                    { model
                        | expectedReturns = Array.empty
                        , statusMessage = Just "Enter a valid start date in YYYY-MM-DD form."
                    }

                ( _, Nothing ) ->
                    { model
                        | expectedReturns = Array.empty
                        , statusMessage = Just "Enter a whole-number holding period in calendar years."
                    }

                ( Just startDate, Just durationYears ) ->
                    if durationYears < 1 then
                        { model
                            | expectedReturns = Array.empty
                            , statusMessage = Just "Duration must be at least 1 calendar year."
                        }

                    else
                        let
                            results =
                                calculateExpectedReturns marketData startDate durationYears

                            derivedMessage =
                                statusMessageFor marketData startDate durationYears results
                        in
                        { model
                            | expectedReturns = results
                            , statusMessage = derivedMessage
                        }


defaultDurationYears : MarketData -> Int
defaultDurationYears marketData =
    case ( firstMarketDate marketData, lastMarketDate marketData ) of
        ( Just firstDate, Just lastDate ) ->
            Basics.max 1 (Basics.min 30 (lastDate.year - firstDate.year))

        _ ->
            1


{-| Parse `market_panel_daily.csv` text into a dataset that is tuned for the simulation work.

Only rows with all required fields are imported:

  - `date`
  - `sp500_close`
  - `gold_close_usd_pm`
  - `fed_funds_rate`
  - `sp500_dividend_yield_monthly`

Rows are skipped when any required field is blank, the row has too few columns to provide
those fields, or any required numeric field parses to `NaN`.

The returned representation keeps:

  - `rows` in chronological order for indexed day-offset calculations
  - `rowIndexByDate` for fast exact date lookup
  - prefix products for gold and S&P 500 carry/dividend multipliers so rolling simulations
    do not need to re-fold the same holding windows over and over

-}
parseMarketData : String -> Result String MarketData
parseMarketData rawCsv =
    case nonEmptyLines rawCsv of
        [] ->
            Err "The inlined market panel CSV is empty."

        headerLine :: rowLines ->
            case requiredColumnIndices (buildHeaderIndex headerLine) of
                Nothing ->
                    Err "CSV header is missing one or more required columns: date, sp500_close, gold_close_usd_pm, fed_funds_rate, sp500_dividend_yield_monthly."

                Just indices ->
                    let
                        validRows =
                            rowLines
                                |> List.filterMap (parseMarketRow indices)

                        rowArray =
                            Array.fromList validRows
                    in
                    if Array.length rowArray == 0 then
                        Err "No valid rows remain after filtering missing-column and NaN rows."

                    else
                        Ok
                            { rows = rowArray
                            , rowIndexByDate = buildRowIndexByDate rowArray
                            , goldCarryPrefixes = buildCarryPrefixes goldCarryMultiplier rowArray
                            , sp500CarryPrefixes = buildCarryPrefixes sp500CarryMultiplier rowArray
                            , sourceRowCount = List.length rowLines
                            , skippedRowCount = List.length rowLines - Array.length rowArray
                            }


{-| Compute the expected return series for gold and the S&P 500 over a fixed holding period.

This function follows the exact process described for the task:

  1. Start from the first imported market row whose date is on or after `startDate`.
  2. Interpret `durationYears` as a calendar-year holding period.
  3. For each buy row, derive the target sell date as:

         buy date + durationYears calendar years

     and choose the sell row as the first imported market row whose date is on or after that
     derived target date.
  4. Continue computing one result per imported row until no such sell row remains in the dataset.
  5. Assume that every simulation starts by spending `1.0` unit of cash on the buy date.
     That gives an initial asset stack of:

         initial stack = 1.0 / buy price

     The final profit is then computed as:

         final sale proceeds - 1.0

     This keeps the output scale-free. If actual capital is `X`, multiply the reported result by
     `X` to recover the cash profit.

  6. Gold daily carry:

     - Use `fed_funds_rate` from each holding-day row.
     - Apply the annual carry rate `0.001 * fed_funds_rate`.
     - Normalize it to one day with `abs((0.001 * fed_funds_rate) / 365)`.
     - The daily cash earned is that daily rate times the current gold stack value.
     - The earned cash is immediately used to buy more gold at that same day's
       `gold_close_usd_pm`, and the additional gold is added to the stack.

  7. S&P 500 daily carry/dividend reinvestment:

     - Use the annual rate `0.001 + sp500_dividend_yield_monthly`.
       The fixed `0.001` is the required 0.1% annual add-on.
     - Normalize it to one day by dividing by `365`.
     - The daily cash earned is that daily rate times the current S&P 500 stack value.
     - The earned cash is immediately used to buy more S&P 500 exposure at that same day's
       `sp500_close`, and the additional exposure is added to the stack.

  8. On the derived sell row, sell the entire stack at that row's price.

The output array contains one element per eligible buy date. Each element records the buy date,
the derived sell date, the holding period in calendar years, and the expected cash profit for
gold and for the S&P 500 under the rules above.

Important implementation detail: because each day's reinvestment is immediately converted back
into the same asset at that day's price, the stack growth for that day is equivalent to
multiplying the stack by `(1 + dailyRate)`. The function uses prefix products of those daily
multipliers so the result is mathematically identical to the step-by-step process above while
staying efficient across many rolling windows.

When the imported dataset is monthly rather than daily, the same daily-rate logic is applied over
the actual calendar-day gap between adjacent rows. For example, a month-end row followed by the
next month-end row compounds the relevant daily multiplier once for every calendar day in that
interval.

Rows with missing required columns or `NaN` values are already removed by `parseMarketData`,
so every row in `marketData` is assumed to be usable.

-}
calculateExpectedReturns : MarketData -> CalendarDate -> Int -> Array ExpectedReturnPoint
calculateExpectedReturns marketData startDate durationYears =
    if durationYears < 1 then
        Array.empty

    else
        case simulationStartIndex marketData startDate of
            Nothing ->
                Array.empty

            Just firstStartIndex ->
                List.range firstStartIndex (Array.length marketData.rows - 1)
                    |> List.filterMap (expectedReturnAtIndex marketData durationYears)
                    |> Array.fromList


simulationStartIndex : MarketData -> CalendarDate -> Maybe Int
simulationStartIndex marketData startDate =
    let
        dateKey =
            calendarDateToKey startDate
    in
    case Dict.get dateKey marketData.rowIndexByDate of
        Just exactIndex ->
            Just exactIndex

        Nothing ->
            firstIndexOnOrAfter dateKey marketData.rows


expectedReturnAtIndex : MarketData -> Int -> Int -> Maybe ExpectedReturnPoint
expectedReturnAtIndex marketData durationYears startIndex =
    case Array.get startIndex marketData.rows of
        Just buyRow ->
            let
                sellTargetDate =
                    addYearsToDate durationYears buyRow.date
            in
            case firstIndexOnOrAfter (calendarDateToKey sellTargetDate) marketData.rows of
                Just sellIndex ->
                    case Array.get sellIndex marketData.rows of
                        Just sellRow ->
                            let
                                goldCarryFactor =
                                    carryFactorBetween marketData.goldCarryPrefixes startIndex sellIndex

                                sp500CarryFactor =
                                    carryFactorBetween marketData.sp500CarryPrefixes startIndex sellIndex

                                goldExitValue =
                                    exitValuePerUnitCapital buyRow.goldCloseUsdPm sellRow.goldCloseUsdPm goldCarryFactor

                                sp500ExitValue =
                                    exitValuePerUnitCapital buyRow.sp500Close sellRow.sp500Close sp500CarryFactor
                            in
                            Just
                                { buyDate = buyRow.date
                                , sellDate = sellRow.date
                                , durationYears = durationYears
                                , goldExpectedReturn = goldExitValue - initialCapital
                                , sp500ExpectedReturn = sp500ExitValue - initialCapital
                                }

                        Nothing ->
                            Nothing

                Nothing ->
                    Nothing

        Nothing ->
            Nothing


initialCapital : Float
initialCapital =
    1


exitValuePerUnitCapital : Float -> Float -> Float -> Float
exitValuePerUnitCapital buyPrice sellPrice carryFactor =
    if buyPrice <= 0 then
        initialCapital

    else
        ((initialCapital / buyPrice) * carryFactor) * sellPrice


carryFactorBetween : Array Float -> Int -> Int -> Float
carryFactorBetween prefixes startIndex endExclusive =
    case ( Array.get startIndex prefixes, Array.get endExclusive prefixes ) of
        ( Just startPrefix, Just endPrefix ) ->
            if startPrefix == 0 then
                1

            else
                endPrefix / startPrefix

        _ ->
            1


goldCarryMultiplier : MarketRow -> Float
goldCarryMultiplier row =
    1 + Basics.abs ((0.001 * row.fedFundsRate) / 365)


sp500CarryMultiplier : MarketRow -> Float
sp500CarryMultiplier row =
    1 + ((0.001 + row.sp500DividendYieldMonthly) / 365)


buildCarryPrefixes : (MarketRow -> Float) -> Array MarketRow -> Array Float
buildCarryPrefixes multiplier rows =
    buildCarryPrefixesHelp multiplier rows 0 1 [ 1 ]


buildCarryPrefixesHelp : (MarketRow -> Float) -> Array MarketRow -> Int -> Float -> List Float -> Array Float
buildCarryPrefixesHelp multiplier rows index runningProduct reversedPrefixes =
    if index >= Array.length rows - 1 then
        Array.fromList (List.reverse reversedPrefixes)

    else
        case ( Array.get index rows, Array.get (index + 1) rows ) of
            ( Just currentRow, Just nextRow ) ->
                let
                    nextProduct =
                        runningProduct
                            * intervalCarryMultiplier (multiplier currentRow) currentRow.date nextRow.date
                in
                buildCarryPrefixesHelp multiplier rows (index + 1) nextProduct (nextProduct :: reversedPrefixes)

            _ ->
                Array.fromList (List.reverse reversedPrefixes)


intervalCarryMultiplier : Float -> CalendarDate -> CalendarDate -> Float
intervalCarryMultiplier dailyMultiplier fromDate toDate =
    let
        intervalDays =
            Basics.max 0 (daysBetweenDates fromDate toDate)
    in
    dailyMultiplier ^ toFloat intervalDays


buildRowIndexByDate : Array MarketRow -> Dict Int Int
buildRowIndexByDate rows =
    rows
        |> Array.toIndexedList
        |> List.map (\( index, row ) -> ( row.dateKey, index ))
        |> Dict.fromList


requiredColumnIndices : Dict String Int -> Maybe RequiredColumnIndices
requiredColumnIndices headerIndex =
    Maybe.map5
        (\dateIndex sp500CloseIndex goldCloseIndex fedFundsRateIndex sp500DividendYieldMonthlyIndex ->
            { date = dateIndex
            , sp500Close = sp500CloseIndex
            , goldCloseUsdPm = goldCloseIndex
            , fedFundsRate = fedFundsRateIndex
            , sp500DividendYieldMonthly = sp500DividendYieldMonthlyIndex
            }
        )
        (Dict.get "date" headerIndex)
        (Dict.get "sp500_close" headerIndex)
        (Dict.get "gold_close_usd_pm" headerIndex)
        (Dict.get "fed_funds_rate" headerIndex)
        (Dict.get "sp500_dividend_yield_monthly" headerIndex)


buildHeaderIndex : String -> Dict String Int
buildHeaderIndex headerLine =
    headerLine
        |> String.split ","
        |> List.map String.trim
        |> List.indexedMap Tuple.pair
        |> List.map (\( index, columnName ) -> ( columnName, index ))
        |> Dict.fromList


parseMarketRow : RequiredColumnIndices -> String -> Maybe MarketRow
parseMarketRow indices line =
    let
        columns =
            Array.fromList (String.split "," line)
    in
    Maybe.map5
        (\isoDate sp500Close goldCloseUsdPm fedFundsRate sp500DividendYieldMonthly ->
            { isoDate = isoDate
            , sp500Close = sp500Close
            , goldCloseUsdPm = goldCloseUsdPm
            , fedFundsRate = fedFundsRate
            , sp500DividendYieldMonthly = sp500DividendYieldMonthly
            }
        )
        (getRequiredCell indices.date columns)
        (parseRequiredFloat indices.sp500Close columns)
        (parseRequiredFloat indices.goldCloseUsdPm columns)
        (parseRequiredFloat indices.fedFundsRate columns)
        (parseRequiredFloat indices.sp500DividendYieldMonthly columns)
        |> Maybe.andThen
            (\rawRow ->
                parseIsoDate rawRow.isoDate
                    |> Maybe.map
                        (\date ->
                            { date = date
                            , dateKey = calendarDateToKey date
                            , isoDate = rawRow.isoDate
                            , sp500Close = rawRow.sp500Close
                            , goldCloseUsdPm = rawRow.goldCloseUsdPm
                            , fedFundsRate = rawRow.fedFundsRate
                            , sp500DividendYieldMonthly = rawRow.sp500DividendYieldMonthly
                            }
                        )
            )


parseRequiredFloat : Int -> Array String -> Maybe Float
parseRequiredFloat index columns =
    getRequiredCell index columns
        |> Maybe.andThen parseFiniteFloat


getRequiredCell : Int -> Array String -> Maybe String
getRequiredCell index columns =
    Array.get index columns
        |> Maybe.map String.trim
        |> Maybe.andThen
            (\cell ->
                if cell == "" then
                    Nothing

                else
                    Just cell
            )


parseFiniteFloat : String -> Maybe Float
parseFiniteFloat rawValue =
    case String.toFloat rawValue of
        Just parsedValue ->
            if Basics.isNaN parsedValue then
                Nothing

            else
                Just parsedValue

        Nothing ->
            Nothing


nonEmptyLines : String -> List String
nonEmptyLines rawText =
    rawText
        |> String.lines
        |> List.map String.trim
        |> List.filter
            (\line ->
                line /= "" && not (String.startsWith "<!--" line)
            )


parseIsoDate : String -> Maybe CalendarDate
parseIsoDate isoDate =
    case String.split "-" isoDate of
        [ yearString, monthString, dayString ] ->
            case ( String.toInt yearString, String.toInt monthString, String.toInt dayString ) of
                ( Just year, Just month, Just day ) ->
                    if month >= 1 && month <= 12 && day >= 1 && day <= 31 then
                        Just { year = year, month = month, day = day }

                    else
                        Nothing

                _ ->
                    Nothing

        _ ->
            Nothing


calendarDateToKey : CalendarDate -> Int
calendarDateToKey date =
    (date.year * 10000) + (date.month * 100) + date.day


daysBetweenDates : CalendarDate -> CalendarDate -> Int
daysBetweenDates fromDate toDate =
    daysSinceEpoch toDate - daysSinceEpoch fromDate


daysSinceEpoch : CalendarDate -> Int
daysSinceEpoch date =
    daysBeforeYear date.year + daysBeforeMonth date.year date.month + (date.day - 1)


daysBeforeYear : Int -> Int
daysBeforeYear year =
    let
        previousYear =
            year - 1
    in
    (previousYear * 365)
        + (previousYear // 4)
        - (previousYear // 100)
        + (previousYear // 400)


daysBeforeMonth : Int -> Int -> Int
daysBeforeMonth year month =
    let
        baseDays =
            case month of
                1 ->
                    0

                2 ->
                    31

                3 ->
                    59

                4 ->
                    90

                5 ->
                    120

                6 ->
                    151

                7 ->
                    181

                8 ->
                    212

                9 ->
                    243

                10 ->
                    273

                11 ->
                    304

                12 ->
                    334

                _ ->
                    0
    in
    if month > 2 && isLeapYear year then
        baseDays + 1

    else
        baseDays


addYearsToDate : Int -> CalendarDate -> CalendarDate
addYearsToDate yearsToAdd date =
    let
        targetYear =
            date.year + yearsToAdd
    in
    { year = targetYear
    , month = date.month
    , day = Basics.min date.day (lastDayOfMonth targetYear date.month)
    }


lastDayOfMonth : Int -> Int -> Int
lastDayOfMonth year month =
    case month of
        2 ->
            if isLeapYear year then
                29

            else
                28

        4 ->
            30

        6 ->
            30

        9 ->
            30

        11 ->
            30

        _ ->
            31


isLeapYear : Int -> Bool
isLeapYear year =
    (Basics.modBy 400 year == 0) || ((Basics.modBy 4 year == 0) && (Basics.modBy 100 year /= 0))


formatDate : CalendarDate -> String
formatDate date =
    String.fromInt date.year
        ++ "-"
        ++ padTwoDigits date.month
        ++ "-"
        ++ padTwoDigits date.day


padTwoDigits : Int -> String
padTwoDigits number =
    if number < 10 then
        "0" ++ String.fromInt number

    else
        String.fromInt number


firstMarketDate : MarketData -> Maybe CalendarDate
firstMarketDate marketData =
    marketData.rows
        |> Array.get 0
        |> Maybe.map .date


lastMarketDate : MarketData -> Maybe CalendarDate
lastMarketDate marketData =
    lastArrayItem marketData.rows
        |> Maybe.map .date


lastArrayItem : Array a -> Maybe a
lastArrayItem arrayValue =
    let
        itemCount =
            Array.length arrayValue
    in
    if itemCount == 0 then
        Nothing

    else
        Array.get (itemCount - 1) arrayValue


firstIndexOnOrAfter : Int -> Array MarketRow -> Maybe Int
firstIndexOnOrAfter targetDateKey rows =
    let
        search low high bestSoFar =
            if low > high then
                bestSoFar

            else
                let
                    middle =
                        low + ((high - low) // 2)
                in
                case Array.get middle rows of
                    Nothing ->
                        bestSoFar

                    Just row ->
                        if row.dateKey < targetDateKey then
                            search (middle + 1) high bestSoFar

                        else
                            search low (middle - 1) (Just middle)
    in
    search 0 (Array.length rows - 1) Nothing


statusMessageFor : MarketData -> CalendarDate -> Int -> Array ExpectedReturnPoint -> Maybe String
statusMessageFor marketData requestedStartDate durationYears results =
    case Array.get 0 results of
        Just firstPoint ->
            if calendarDateToKey firstPoint.buyDate == calendarDateToKey requestedStartDate then
                Nothing

            else
                Just
                    ("The first simulated buy date is "
                        ++ formatDate firstPoint.buyDate
                        ++ " because that is the first imported market row on or after "
                        ++ formatDate requestedStartDate
                        ++ "."
                    )

        Nothing ->
            Just
                ("No eligible buy dates remain for "
                    ++ formatDate requestedStartDate
                    ++ " with a duration of "
                    ++ String.fromInt durationYears
                    ++ " calendar years. The last valid imported market date is "
                    ++ (lastMarketDate marketData |> Maybe.map formatDate |> Maybe.withDefault "n/a")
                    ++ "."
                )


downsampleExpectedReturns : Int -> Array ExpectedReturnPoint -> List ExpectedReturnChartPoint
downsampleExpectedReturns maxPointCount expectedReturns =
    let
        totalPointCount =
            Array.length expectedReturns

        samplingStep =
            Basics.max 1 (ceiling (toFloat totalPointCount / toFloat (Basics.max 1 maxPointCount)))
    in
    expectedReturns
        |> Array.toIndexedList
        |> List.filter
            (\( index, _ ) ->
                Basics.modBy samplingStep index == 0 || index == totalPointCount - 1
            )
        |> List.map
            (\( index, point ) ->
                { index = toFloat index
                , goldReturn = point.goldExpectedReturn
                , sp500Return = point.sp500ExpectedReturn
                }
            )


summarizeExpectedReturns : Array ExpectedReturnPoint -> Maybe ChartSummary
summarizeExpectedReturns expectedReturns =
    case ( summarizeAssetReturns .goldExpectedReturn expectedReturns, summarizeAssetReturns .sp500ExpectedReturn expectedReturns ) of
        ( Just goldSummary, Just sp500Summary ) ->
            let
                aggregate =
                    Array.foldl
                        (\point acc ->
                            let
                                spread =
                                    point.goldExpectedReturn - point.sp500ExpectedReturn

                                ( nextGoldOutperformCount, nextSp500OutperformCount, nextTiedCount ) =
                                    if spread > 0 then
                                        ( acc.goldOutperformCount + 1, acc.sp500OutperformCount, acc.tiedCount )

                                    else if spread < 0 then
                                        ( acc.goldOutperformCount, acc.sp500OutperformCount + 1, acc.tiedCount )

                                    else
                                        ( acc.goldOutperformCount, acc.sp500OutperformCount, acc.tiedCount + 1 )
                            in
                            { count = acc.count + 1
                            , goldOutperformCount = nextGoldOutperformCount
                            , sp500OutperformCount = nextSp500OutperformCount
                            , tiedCount = nextTiedCount
                            , totalSpread = acc.totalSpread + spread
                            }
                        )
                        { count = 0
                        , goldOutperformCount = 0
                        , sp500OutperformCount = 0
                        , tiedCount = 0
                        , totalSpread = 0
                        }
                        expectedReturns
            in
            if aggregate.count == 0 then
                Nothing

            else
                Just
                    { comparedWindows = aggregate.count
                    , goldOutperformCount = aggregate.goldOutperformCount
                    , sp500OutperformCount = aggregate.sp500OutperformCount
                    , tiedCount = aggregate.tiedCount
                    , averageSpread = aggregate.totalSpread / toFloat aggregate.count
                    , gold = goldSummary
                    , sp500 = sp500Summary
                    }

        _ ->
            Nothing


summarizeAssetReturns : (ExpectedReturnPoint -> Float) -> Array ExpectedReturnPoint -> Maybe AssetReturnSummary
summarizeAssetReturns accessor expectedReturns =
    let
        aggregate =
            Array.foldl
                (\point acc ->
                    let
                        returnValue =
                            accessor point

                        currentExtreme =
                            { buyDate = point.buyDate
                            , value = returnValue
                            }
                    in
                    { values = returnValue :: acc.values
                    , total = acc.total + returnValue
                    , count = acc.count + 1
                    , positiveCount =
                        if returnValue > 0 then
                            acc.positiveCount + 1

                        else
                            acc.positiveCount
                    , best = updateBestExtreme currentExtreme acc.best
                    , worst = updateWorstExtreme currentExtreme acc.worst
                    }
                )
                { values = []
                , total = 0
                , count = 0
                , positiveCount = 0
                , best = Nothing
                , worst = Nothing
                }
                expectedReturns
    in
    case ( aggregate.count, aggregate.best, aggregate.worst ) of
        ( count, Just best, Just worst ) ->
            Just
                { averageReturn = aggregate.total / toFloat count
                , medianReturn = medianOfFloats aggregate.values
                , best = best
                , worst = worst
                , positiveRate = toFloat aggregate.positiveCount / toFloat count
                }

        _ ->
            Nothing


updateBestExtreme : ReturnExtreme -> Maybe ReturnExtreme -> Maybe ReturnExtreme
updateBestExtreme candidate currentBest =
    case currentBest of
        Nothing ->
            Just candidate

        Just bestSoFar ->
            if candidate.value > bestSoFar.value then
                Just candidate

            else
                currentBest


updateWorstExtreme : ReturnExtreme -> Maybe ReturnExtreme -> Maybe ReturnExtreme
updateWorstExtreme candidate currentWorst =
    case currentWorst of
        Nothing ->
            Just candidate

        Just worstSoFar ->
            if candidate.value < worstSoFar.value then
                Just candidate

            else
                currentWorst


medianOfFloats : List Float -> Float
medianOfFloats values =
    let
        sortedValues =
            Array.fromList (List.sort values)

        valueCount =
            Array.length sortedValues

        upperMiddleIndex =
            valueCount // 2

        lowerMiddleIndex =
            Basics.max 0 (upperMiddleIndex - 1)
    in
    if valueCount == 0 then
        0

    else if Basics.modBy 2 valueCount == 1 then
        sortedValues
            |> Array.get upperMiddleIndex
            |> Maybe.withDefault 0

    else
        let
            lowerMiddleValue =
                sortedValues
                    |> Array.get lowerMiddleIndex
                    |> Maybe.withDefault 0

            upperMiddleValue =
                sortedValues
                    |> Array.get upperMiddleIndex
                    |> Maybe.withDefault 0
        in
        (lowerMiddleValue + upperMiddleValue) / 2


expectedReturnDomain : Array ExpectedReturnPoint -> ( Float, Float )
expectedReturnDomain expectedReturns =
    let
        values =
            Array.foldl
                (\point acc ->
                    point.goldExpectedReturn :: point.sp500ExpectedReturn :: acc
                )
                []
                expectedReturns
    in
    case ( List.minimum values, List.maximum values ) of
        ( Just lowValue, Just highValue ) ->
            let
                boundedLowValue =
                    Basics.min 0 lowValue

                boundedHighValue =
                    Basics.max 0 highValue
            in
            if boundedLowValue == boundedHighValue then
                let
                    padding =
                        Basics.max 0.05 (Basics.abs boundedLowValue * 0.1)
                in
                ( boundedLowValue - padding, boundedHighValue + padding )

            else
                let
                    padding =
                        (boundedHighValue - boundedLowValue) * 0.08
                in
                ( boundedLowValue - padding, boundedHighValue + padding )

        _ ->
            ( -0.1, 0.1 )


chartDateLabel : Array ExpectedReturnPoint -> Float -> String
chartDateLabel expectedReturns rawIndex =
    let
        maxIndex =
            Basics.max 0 (Array.length expectedReturns - 1)

        safeIndex =
            clampInt 0 maxIndex (round rawIndex)
    in
    expectedReturns
        |> Array.get safeIndex
        |> Maybe.map (.buyDate >> formatChartDate)
        |> Maybe.withDefault ""


formatChartDate : CalendarDate -> String
formatChartDate date =
    String.fromInt date.year ++ "-" ++ padTwoDigits date.month


formatSignedDecimal : Int -> Float -> String
formatSignedDecimal digits number =
    let
        roundedNumber =
            roundTo digits number

        prefix =
            if roundedNumber > 0 then
                "+"

            else
                ""
    in
    prefix ++ String.fromFloat roundedNumber


formatPercent : Float -> String
formatPercent rate =
    String.fromFloat (roundTo 1 (rate * 100)) ++ "%"


roundTo : Int -> Float -> Float
roundTo digits number =
    let
        scale =
            toFloat (10 ^ digits)
    in
    toFloat (round (number * scale)) / scale


clampInt : Int -> Int -> Int -> Int
clampInt low high valueToClamp =
    Basics.max low (Basics.min high valueToClamp)
