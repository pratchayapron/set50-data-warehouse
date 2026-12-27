# SET50 Market & Macro Data Warehouse

Data Warehouse ที่รวบรวมราคาหุ้น SET50 รายวันย้อนหลังตั้งแต่ปี 2021 กับอัตราแลกเปลี่ยนและอัตราดอกเบี้ยจากธนาคารแห่งประเทศไทย (ธปท.) จัดเก็บใน PostgreSQL แบบ Star Schema แล้วนำเสนอผ่าน Power BI

## คำถามธุรกิจ

| รหัส | คำถาม |
| --- | --- |
| BQ1 | Sector ไหนให้ผลตอบแทนดีที่สุด |
| BQ2 | หุ้นตัวไหนให้ผลตอบแทนคุ้มค่าเมื่อเทียบกับความเสี่ยง (Sharpe ratio) |
| BQ3 | หุ้นแต่ละตัวร่วงหนักสุดเท่าไร และใช้กี่วันจึงฟื้นตัว (Max drawdown) |
| BQ4 | หุ้นแต่ละกลุ่มเคลื่อนไหวอย่างไรหลัง กนง. เปลี่ยนดอกเบี้ยนโยบาย |
| BQ5 | ผลตอบแทนของแต่ละกลุ่มสัมพันธ์กับค่าเงินบาทอย่างไร |
| BQ6 | ภาพรวมและความผันผวนของตลาดเป็นอย่างไร |
| BQ7 | ราคา ปริมาณซื้อขาย และแนวโน้มของหุ้นรายตัว |

> โปรเจกต์นี้วิเคราะห์ข้อมูลย้อนหลัง (Descriptive analytics) ไม่ใช่การทำนายราคาและไม่ใช่คำแนะนำการลงทุน

## ตัวอย่าง Dashboard

### Market Overview
![Market Overview](docs/Screenshots/page1.png)

### Sector Performance
![Sector Performance](docs/Screenshots/page2.png)

### Risk & Return
![Risk & Return](docs/Screenshots/page3.png)

### Macro Impact
![Macro Impact](docs/Screenshots/page4.png)

### Stock Drilldown
![Stock Drilldown](docs/Screenshots/page5.png)

## สถาปัตยกรรม

```
yfinance (ราคาหุ้น) ─┐
BOT API (FX, ดอกเบี้ย) ─┼─> Python extract ─> data/raw ─> staging ─SQL─> dw (Star schema) ─SQL─> mart (views) ─> Power BI
Seed CSV (SET50, กนง.) ─┘
```

| ชั้น | อยู่ที่ | หน้าที่ |
| --- | --- | --- |
| Raw files | `data/raw/` | ไฟล์ดิบจากแหล่งข้อมูล เก็บไว้โหลดซ้ำได้ |
| staging | schema `staging` | ข้อมูลของรอบที่รันล่าสุด หน้าตาเหมือนต้นทาง ยังไม่แปลงชนิดข้อมูล |
| dw | schema `dw` | Star schema ที่ทำความสะอาดแล้ว เก็บประวัติทั้งหมด |
| mart | schema `mart` | Views ที่ตอบคำถามธุรกิจ ให้ Power BI ดึงไปใช้ |

รายละเอียดตารางและคอลัมน์อยู่ใน [docs/data_dictionary.md](docs/data_dictionary.md) ส่วนรายละเอียด Dashboard และ DAX measures อยู่ใน [docs/dashboard.md](docs/dashboard.md)

## เครื่องมือ

Python (pandas, yfinance, requests, SQLAlchemy), PostgreSQL, SQL, Power BI, pytest

## ผลการโหลดข้อมูล

| ตาราง | จำนวนแถว |
| --- | --- |
| dim_stock | 50 |
| fact_daily_price | 70,737 |
| fact_fx_rate | 5,776 |
| fact_interest_rate | 2,408 |
| fact_policy_decision | 15 |

ผลการตรวจคุณภาพข้อมูลทุกรอบบันทึกในตาราง `dw.dq_log`

## การติดตั้งและใช้งาน

ต้องมี Python 3.12+, PostgreSQL 16+ และ Power BI Desktop จากนั้นสร้างฐานข้อมูลชื่อ `set50_dw`

```powershell
py -m venv .venv
.venv\Scripts\Activate.ps1
pip install -r requirements.txt
copy .env.example .env      # กำหนดรหัสผ่านฐานข้อมูลและ BOT API token
python pipeline.py
```

| คำสั่ง | การทำงาน |
| --- | --- |
| `python pipeline.py` | รันแรกโหลดย้อนหลังตั้งแต่ `START_DATE` รันถัดไปดึงเฉพาะข้อมูลใหม่ (Incremental load) |
| `python pipeline.py --full` | โหลดใหม่ทั้งหมด |
| `python pipeline.py --skip-bot` | ดึงเฉพาะราคาหุ้น |
| `python pipeline.py --sql-only` | รันเฉพาะขั้นตอน SQL |
| `python -m pytest` | รัน unit tests |

BOT API token ขอได้ที่ [portal.api.bot.or.th](https://portal.api.bot.or.th/) โดย Subscribe API อัตราแลกเปลี่ยนเฉลี่ย (และ Interbank Transaction Rates หากต้องการดอกเบี้ยระหว่างธนาคาร) หากไม่กำหนด token ระบบจะข้ามข้อมูลค่าเงินและดอกเบี้ยระหว่างธนาคาร

## โครงสร้างโฟลเดอร์

```
pipeline.py                รันทุกขั้นตอนด้วยคำสั่งเดียว
src/config.py              อ่านค่าจาก .env
src/db.py                  เชื่อมต่อ PostgreSQL
src/extract_prices.py      ดึงราคาหุ้นจาก Yahoo Finance
src/extract_bot.py         ดึงค่าเงินและดอกเบี้ยจาก BOT API
src/load_staging.py        นำไฟล์ดิบและ seed เข้า schema staging
src/run_sql.py             รันไฟล์ SQL ตามลำดับ และสรุปผล
sql/01_create_schemas.sql  สร้าง schema staging, dw, mart
sql/02_create_staging.sql  ตาราง staging
sql/03_create_dw.sql       ตาราง Fact/Dimension พร้อม PK, FK, index
sql/04_load_dimensions.sql เติม dim_date, dim_stock, dim_currency, dim_rate_type
sql/05_load_facts.sql      Upsert ตาราง Fact และคำนวณ return
sql/06_data_quality.sql    ตรวจคุณภาพข้อมูล บันทึกลง dw.dq_log
sql/07_mart_views.sql      Views สำหรับ Power BI
data/seed/                 รายชื่อ SET50 + Sector, ประวัติดอกเบี้ยนโยบาย
docs/                      Data dictionary, ER diagram, รายละเอียด Dashboard
tests/                     Unit tests
```

## แหล่งข้อมูล

| ข้อมูล | แหล่ง | หมายเหตุ |
| --- | --- | --- |
| ราคาหุ้นรายวัน | Yahoo Finance ผ่าน [yfinance](https://github.com/ranaroussi/yfinance) | ไม่ใช่ API ทางการ อาจโดนจำกัดจำนวนครั้ง ถ้าเจอให้รอแล้วรันใหม่ |
| อัตราแลกเปลี่ยน, ดอกเบี้ยระหว่างธนาคาร | [BOT API](https://portal.api.bot.or.th/) | ขอได้ครั้งละไม่เกิน 31 วัน, โควตาประมาณ 200 ครั้งต่อชั่วโมง |
| รายชื่อ SET50 และ Sector | [ตลท. SET50/SET100 ครึ่งแรกปี 2569](https://media.set.or.th/set/Documents/2025/Dec/SET50_100_H1_2026.pdf) ปรับตามประกาศรอบครึ่งหลังปี 2569 และครึ่งแรกปี 2570 | ใช้ชุดที่มีผล 1 ม.ค. - 30 มิ.ย. 2570 |
| ดอกเบี้ยนโยบาย | [ธปท. Policy Interest Rate](https://www.bot.or.th/en/our-roles/monetary-policy/mpc-publication/policy-interest-rate.html) | เก็บเป็น seed file เพราะเปลี่ยนไม่กี่ครั้งต่อปี เพิ่มแถวเมื่อ กนง. เปลี่ยนอัตรา |

เมื่อ ตลท. ประกาศรายชื่อ SET50 รอบใหม่ (ทุก 6 เดือน) อัปเดต `data/seed/set50_constituents.csv` แล้วรัน pipeline หุ้นใหม่จะถูกโหลดย้อนหลังให้อัตโนมัติ ส่วนหุ้นที่ออกจะถูกตั้ง `is_set50_current = false`

## ข้อจำกัดของข้อมูล

- **Yahoo ไม่มีประวัติดัชนี SET และ SET50** (มีแค่ค่าล่าสุด) จึงสร้างดัชนี SET50 แบบถ่วงน้ำหนักเท่ากัน (Equal-weighted) เองใน `mart.vw_market_daily` ค่านี้ไม่เท่ากับดัชนี SET50 ทางการที่ถ่วงน้ำหนักด้วยมูลค่าตลาด
- **BANPU:** หลังควบรวมกับ BPP (หุ้นใหม่เริ่มซื้อขาย ส.ค. 2569) Yahoo ไม่มีข้อมูลตั้งแต่ 12 ส.ค. ถึงกลาง ธ.ค. 2569 ระบบแจ้งเป็น `price_gap_over_14_days` (หรือ `stale_ticker` ถ้ายังไม่มีข้อมูลล่าสุด) และไม่นับ Return ที่ข้ามช่วงว่างเกิน 14 วัน
- **ราคาปิดอยู่นอกช่วง High-Low:** ข้อมูลจาก Yahoo ราว 90 แถวมีราคาปิดสูงหรือต่ำกว่าช่วงราคาของวันเล็กน้อย ระบบแจ้งเป็น WARN แต่ยังเก็บไว้ เพราะ Return ใช้ราคาปิดเป็นหลัก
- **วันที่ Volume = 0:** Yahoo ใส่ราคาเดิมซ้ำในวันที่ไม่มีการซื้อขาย (เช่น THAI ถูกพักการซื้อขายช่วงฟื้นฟูกิจการ) และบางวันในปี 2024 ข้อมูล Volume หาย ระบบไม่คำนวณ Return ของวันเหล่านี้
- **ราคากระโดดเกิน 30%:** ตลท. จำกัดการขึ้นลงไม่เกิน 30% ต่อวัน การกระโดดที่มากกว่านั้นจึงมาจากเหตุการณ์ของบริษัท เช่น SCB ปรับโครงสร้างเป็น SCBX หรือ TRUE ควบรวมกับ DTAC ระบบตัด Return วันนั้นออกและบันทึกใน `dq_log`
- **ประวัติสั้น:** GULF (ตัวใหม่หลังควบรวมกับ INTUCH เริ่ม เม.ย. 2025), SCB (เริ่ม เม.ย. 2022), OR (เข้าตลาด ก.พ. 2021)
- **Survivorship bias:** ใช้รายชื่อ SET50 ปัจจุบันย้อนหลังทั้ง 5 ปี หุ้นที่เคยอยู่ใน SET50 แล้วหลุดออกไปจะไม่ถูกนับ ผลตอบแทนย้อนหลังจึงอาจดูดีกว่าความจริง
