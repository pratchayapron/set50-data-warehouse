# Data Dictionary

Returns เป็นทศนิยม: 0.05 = +5% ทุกตารางใช้ `date_key` รูปแบบ YYYYMMDD (เช่น 20260131) เชื่อมกับ `dim_date`

## ER Diagram (Star Schema)

```mermaid
erDiagram
    dim_date ||--o{ fact_daily_price : date_key
    dim_date ||--o{ fact_fx_rate : date_key
    dim_date ||--o{ fact_interest_rate : date_key
    dim_date ||--o{ fact_policy_decision : date_key
    dim_stock ||--o{ fact_daily_price : stock_key
    dim_currency ||--o{ fact_fx_rate : currency_key
    dim_rate_type ||--o{ fact_interest_rate : rate_type_key
```

## Dimension tables (schema `dw`)

### dim_date
หนึ่งแถวต่อหนึ่งวันตามปฏิทิน ตั้งแต่ 1 ม.ค. 2020 ถึงสิ้นปีถัดไป

| คอลัมน์ | ชนิด | ความหมาย |
| --- | --- | --- |
| date_key | integer, PK | วันที่แบบ YYYYMMDD |
| full_date | date | วันที่ |
| year, quarter, month | smallint | ปี ไตรมาส เดือน |
| month_name | text | ชื่อเดือนย่อ เช่น Jan |
| year_month | text | เช่น 2026-01 ใช้จัดกลุ่มรายเดือน |
| week_of_year | smallint | สัปดาห์ที่ของปี (ISO) |
| day_of_week | smallint | 1 = จันทร์ ... 7 = อาทิตย์ |
| day_name | text | ชื่อวันย่อ |
| is_weekend | boolean | เป็นเสาร์หรืออาทิตย์ |
| is_set_trading_day | boolean | มีหุ้นอย่างน้อยหนึ่งตัวซื้อขาย (Volume > 0) |
| is_bot_business_day | boolean | ธปท. มีอัตราแลกเปลี่ยนวันนั้น |

### dim_stock
หนึ่งแถวต่อหุ้นหนึ่งตัว ใช้ SCD Type 1 (เขียนทับค่าเดิมเมื่อข้อมูลเปลี่ยน)

| คอลัมน์ | ชนิด | ความหมาย |
| --- | --- | --- |
| stock_key | serial, PK | Surrogate key ที่ระบบสร้างเอง |
| ticker | text, unique | ชื่อใน Yahoo เช่น PTT.BK |
| symbol | text | ชื่อย่อหุ้น เช่น PTT |
| company_name | text | ชื่อบริษัท |
| industry | text | กลุ่มอุตสาหกรรมของ ตลท. เช่น Resources |
| sector | text | หมวดธุรกิจของ ตลท. เช่น Energy & Utilities |
| is_set50_current | boolean | อยู่ในรายชื่อ SET50 ล่าสุดหรือไม่ |
| updated_at | timestamptz | เวลาที่แก้ไขล่าสุด |

### dim_currency
| คอลัมน์ | ชนิด | ความหมาย |
| --- | --- | --- |
| currency_key | serial, PK | Surrogate key |
| currency_code | text, unique | USD, EUR, JPY, CNY |
| currency_name | text | ชื่อจาก ธปท. ซึ่งบอกหน่วยด้วย เช่น JPY คิดต่อ 100 เยน |

### dim_rate_type
| คอลัมน์ | ชนิด | ความหมาย |
| --- | --- | --- |
| rate_type_key | serial, PK | Surrogate key |
| rate_code | text, unique | POLICY หรือ INTERBANK_ON |
| rate_name | text | คำอธิบาย |
| source | text | แหล่งที่มา |

## Fact tables (schema `dw`)

### fact_daily_price
Grain: หุ้น 1 ตัว ต่อ 1 วันที่ Yahoo มีข้อมูล PK = (date_key, stock_key)

| คอลัมน์ | ชนิด | ความหมาย |
| --- | --- | --- |
| date_key, stock_key | FK | ไปที่ dim_date, dim_stock |
| open_price, high_price, low_price, close_price | numeric | ราคาเปิด สูงสุด ต่ำสุด ปิด (บาท) |
| adj_close | numeric | ราคาปิดที่ปรับผลของปันผลและการแตกพาร์แล้ว ใช้คำนวณผลตอบแทน |
| volume | bigint | จำนวนหุ้นที่ซื้อขาย |
| daily_return | numeric | adj_close วันนี้ / adj_close วันซื้อขายก่อนหน้า - 1 ว่างเมื่อ Volume = 0 หรือราคากระโดดเกิน 30% |
| log_return | numeric | ln(adj_close วันนี้ / adj_close ก่อนหน้า) ใช้รวมผลตอบแทนหลายวันด้วยการบวก |
| loaded_at | timestamptz | เวลาที่โหลดหรือแก้ไขล่าสุด |

### fact_fx_rate
Grain: สกุลเงิน 1 สกุล ต่อ 1 วันทำการของ ธปท. PK = (date_key, currency_key)

| คอลัมน์ | ชนิด | ความหมาย |
| --- | --- | --- |
| buying_sight, buying_transfer, selling | numeric | อัตราซื้อตั๋วเงิน อัตราซื้อเงินโอน อัตราขาย (บาทต่อหน่วย) |
| mid_rate | numeric | อัตรากลาง |
| daily_change_pct | numeric | % เปลี่ยนแปลงของ mid_rate จากวันก่อน (1.5 = 1.5%) ค่าบวก = บาทอ่อนลง |

### fact_interest_rate
Grain: อัตราดอกเบี้ย 1 ประเภท ต่อ 1 วัน PK = (date_key, rate_type_key)

| คอลัมน์ | ชนิด | ความหมาย |
| --- | --- | --- |
| rate_pct | numeric | อัตราดอกเบี้ย % ต่อปี (2.5 = 2.5%) ดอกเบี้ยนโยบายมีค่าทุกวัน (เติมจากการประกาศครั้งล่าสุด) ส่วน Interbank มีเฉพาะวันทำการ |

### fact_policy_decision
Grain: การเปลี่ยนดอกเบี้ยนโยบาย 1 ครั้ง (Event fact) PK = date_key

| คอลัมน์ | ชนิด | ความหมาย |
| --- | --- | --- |
| previous_rate_pct, new_rate_pct | numeric | อัตราก่อนและหลังประกาศ |
| change_bps | integer | ส่วนต่างหน่วยเป็น basis point (25 = 0.25%) |
| decision | text | Baseline (แถวเริ่มต้น), Hike (ขึ้น), Cut (ลด) |

### dq_log
| คอลัมน์ | ความหมาย |
| --- | --- |
| run_id, run_at | รอบที่รันและเวลา |
| check_name | ชื่อการตรวจ |
| severity | ERROR = ข้อมูลผิด, WARN = ควรตรวจดู, INFO = ข้อจำกัดที่รู้อยู่แล้ว |
| issue_count | จำนวนแถวที่ไม่ผ่าน (0 = ผ่าน) |
| example | ตัวอย่าง |

## Mart views (schema `mart`)

| View | หนึ่งแถวคือ | คอลัมน์สำคัญ | ตอบคำถาม |
| --- | --- | --- | --- |
| vw_stock_daily | หุ้น 1 ตัว 1 วัน | ราคา, daily_return, ma50, ma200 | BQ7 |
| vw_market_daily | 1 วัน | ew_return, ew_index (เริ่มที่ 100), vol_30d_annualized, stocks_count | BQ6 |
| vw_sector_daily | Sector 1 กลุ่ม 1 วัน | sector_return, sector_index, vol_30d_annualized | BQ1, BQ6 |
| vw_rolling_volatility | ตลาดหรือ Sector 1 ชุด 1 วัน | series, vol_30d_annualized | BQ6 |
| vw_sector_monthly_return | Sector 1 กลุ่ม 1 เดือน | monthly_return, trading_days | BQ1 |
| vw_risk_return | หุ้น 1 ตัว (ทั้งช่วงเวลา) | annualized_return, annualized_volatility, sharpe_ratio, max_drawdown, peak/trough/recovery_date, days_to_recover | BQ2, BQ3 |
| vw_policy_event_window | การประกาศ 1 ครั้ง × ช่วง 5/20 วัน × Sector | window_return, stocks_count (Sector = All SET50 stocks คือรวมทุกตัว) | BQ4 |
| vw_fx_sector_daily | Sector 1 กลุ่ม 1 วัน | sector_return, usdthb, usdthb_change | BQ5 |
| vw_fx_sector_correlation | Sector 1 กลุ่ม | correlation, beta_to_usdthb, days | BQ5 |

### สูตรที่ใช้

- **Annualized return** = exp(ค่าเฉลี่ย log_return × 252) - 1 (252 = จำนวนวันซื้อขายโดยประมาณต่อปี)
- **Annualized volatility** = ส่วนเบี่ยงเบนมาตรฐานของ daily_return × √252
- **Sharpe ratio** = (Annualized return - ดอกเบี้ยนโยบายเฉลี่ยช่วงเดียวกัน) / Annualized volatility
- **Max drawdown** = ราคาที่ตกลงมากที่สุดเทียบกับจุดสูงสุดก่อนหน้า (adj_close / จุดสูงสุดก่อนหน้า - 1)
- **Days to recover** = จำนวนวันตามปฏิทินจากจุดต่ำสุดจนราคากลับไปถึงจุดสูงสุดเดิม ว่าง = ยังไม่ฟื้น
- **Equal-weighted index** = 100 × exp(ผลรวมของ ln(1 + ผลตอบแทนเฉลี่ยของหุ้นทุกตัวในวันนั้น))
- **Event window** = ราคาวันซื้อขายสุดท้ายก่อนประกาศ เทียบกับราคาวันที่ 5 หรือ 20 (นับวันประกาศเป็นวันที่ 1)
