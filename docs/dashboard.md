# Power BI Dashboard

ไฟล์: [`powerbi/SET50_Dashboard.pbix`](../powerbi/SET50_Dashboard.pbix) เชื่อมต่อ PostgreSQL แบบ Import mode

## Data model

- ตารางจาก schema `dw` (Dimension และ Fact) และ views จาก schema `mart`
- `dim_date` กำหนดเป็น Date table
- ความสัมพันธ์แบบ One to many, Single direction จาก Dimension ไปยัง Fact และ view

## หน้า Dashboard

| หน้า | เนื้อหา | คำถามธุรกิจ |
| --- | --- | --- |
| Market Overview | ดัชนี SET50 แบบ Equal-weighted, Return YTD, ความผันผวน 30 วัน, USD/THB, ดอกเบี้ยนโยบาย | BQ6 |
| Sector Performance | ผลตอบแทนราย Sector และ Heatmap รายเดือน | BQ1 |
| Risk & Return | Scatter ผลตอบแทนเทียบความผันผวน, Sharpe ratio, Max drawdown | BQ2, BQ3 |
| Macro Impact | ดอกเบี้ยนโยบาย, ผลตอบแทนหลังการประกาศของ กนง., Correlation กับ USD/THB | BQ4, BQ5 |
| Stock Drilldown | ราคาปิด, MA50, MA200, ปริมาณซื้อขายรายหุ้น | BQ7 |

## DAX measures

```dax
SET50 EW Return =
VAR Growth = PRODUCTX ( vw_market_daily, 1 + vw_market_daily[ew_return] )
RETURN IF ( NOT ISBLANK ( Growth ), Growth - 1 )

Return YTD =
VAR MaxDate = MAX ( vw_market_daily[full_date] )
RETURN
    CALCULATE (
        [SET50 EW Return],
        DATESBETWEEN ( dim_date[full_date], DATE ( YEAR ( MaxDate ), 1, 1 ), MaxDate )
    )

Sector Return =
VAR Growth = PRODUCTX ( vw_sector_daily, 1 + vw_sector_daily[sector_return] )
RETURN IF ( NOT ISBLANK ( Growth ), Growth - 1 )

Stock Return =
AVERAGEX (
    VALUES ( dim_stock[symbol] ),
    CALCULATE (
        PRODUCTX (
            FILTER ( fact_daily_price, NOT ISBLANK ( fact_daily_price[daily_return] ) ),
            1 + fact_daily_price[daily_return]
        ) - 1
    )
)

Stock Volatility =
AVERAGEX (
    VALUES ( dim_stock[symbol] ),
    CALCULATE ( STDEV.S ( fact_daily_price[daily_return] ) ) * SQRT ( 252 )
)

Latest EW Index =
VAR LastKey = MAX ( vw_market_daily[date_key] )
RETURN CALCULATE ( MAX ( vw_market_daily[ew_index] ), vw_market_daily[date_key] = LastKey )

Latest Market Vol 30D =
VAR LastKey = MAX ( vw_market_daily[date_key] )
RETURN CALCULATE ( MAX ( vw_market_daily[vol_30d_annualized] ), vw_market_daily[date_key] = LastKey )

Latest USD/THB =
VAR LastKey = CALCULATE ( MAX ( fact_fx_rate[date_key] ), dim_currency[currency_code] = "USD" )
RETURN CALCULATE ( MAX ( fact_fx_rate[mid_rate] ), dim_currency[currency_code] = "USD", fact_fx_rate[date_key] = LastKey )

Current Policy Rate =
VAR LastKey = CALCULATE ( MAX ( fact_interest_rate[date_key] ), dim_rate_type[rate_code] = "POLICY" )
RETURN
    CALCULATE ( MAX ( fact_interest_rate[rate_pct] ), dim_rate_type[rate_code] = "POLICY", fact_interest_rate[date_key] = LastKey ) / 100
```
