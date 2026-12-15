USE PropertyDB;
GO


/* =====================================================================
   STEP 1: جداول الابعاد الخمسة (Dimension tables)
   الفكرة: بدل ما بيانات المنطقة والوسيط والعقار تتكرر في كل صف،
   بنحطها مرة واحدة في جدول بعد ونربطها بمفتاح.
   كل جدول بيتعمل وبيتعبّى فقط لو مش موجود.
   ===================================================================== */

-- dim_location: المواقع (محافظة / مدينة / حي / منطقة فرعية). كل تركيبة مختلفة = صف
IF OBJECT_ID(N'dbo.dim_location', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.dim_location (
        location_key INT IDENTITY(1,1) PRIMARY KEY,          -- مفتاح بيزيد تلقائي
        city NVARCHAR(100), town NVARCHAR(100),
        district NVARCHAR(100), subdistrict NVARCHAR(100));
    INSERT INTO dbo.dim_location (city, town, district, subdistrict)
    SELECT DISTINCT city, town, district, subdistrict FROM dbo.fact_listings;   -- DISTINCT = من غير تكرار
END
GO

-- dim_agent: الوكلاء. صف لكل agent_id
IF OBJECT_ID(N'dbo.dim_agent', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.dim_agent (
        agent_key INT IDENTITY(1,1) PRIMARY KEY,
        agent_id INT NOT NULL UNIQUE,
        agent_name NVARCHAR(100), connected_email NVARCHAR(100));
    INSERT INTO dbo.dim_agent (agent_id, agent_name, connected_email)
    SELECT agent_id, MAX(agent_name), MAX(connected_email)
    FROM dbo.fact_listings WHERE agent_id IS NOT NULL GROUP BY agent_id;
END
GO

-- dim_broker: شركات السمسرة. صف لكل broker_id
IF OBJECT_ID(N'dbo.dim_broker', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.dim_broker (
        broker_key INT IDENTITY(1,1) PRIMARY KEY,
        broker_id INT NOT NULL UNIQUE,
        broker_name NVARCHAR(100), broker_email NVARCHAR(100), broker_phone NVARCHAR(20));
    INSERT INTO dbo.dim_broker (broker_id, broker_name, broker_email, broker_phone)
    SELECT broker_id, MAX(broker_name), MAX(broker_email), MAX(broker_phone)
    FROM dbo.fact_listings WHERE broker_id IS NOT NULL GROUP BY broker_id;
END
GO

-- dim_property: مواصفات العقار (النوع / حالة الانجاز / التفريش / طريقة الدفع / مستوى الاعلان)
IF OBJECT_ID(N'dbo.dim_property', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.dim_property (
        property_key INT IDENTITY(1,1) PRIMARY KEY,
        property_type NVARCHAR(100), completion_status NVARCHAR(100),
        furnished NVARCHAR(100), payment_method NVARCHAR(100), listing_level NVARCHAR(100));
    INSERT INTO dbo.dim_property (property_type, completion_status, furnished, payment_method, listing_level)
    SELECT DISTINCT property_type, completion_status, furnished, payment_method, listing_level
    FROM dbo.fact_listings;
END
GO

-- dim_date: التواريخ (سنة / شهر / يوم واسماءهم). date_key بصيغة 20260303
IF OBJECT_ID(N'dbo.dim_date', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.dim_date (
        date_key INT PRIMARY KEY, full_date DATE,
        [year] INT, [month] INT, month_name NVARCHAR(20), [day] INT, day_name NVARCHAR(20));
    INSERT INTO dbo.dim_date (date_key, full_date, [year], [month], month_name, [day], day_name)
    SELECT YEAR(d)*10000 + MONTH(d)*100 + DAY(d), d, YEAR(d), MONTH(d),
           DATENAME(MONTH, d), DAY(d), DATENAME(WEEKDAY, d)
    FROM (SELECT DISTINCT CAST(listed_date AS date) AS d FROM dbo.fact_listings) x;
END
GO
-- الاعداد المتوقعة: dim_location 1637 | dim_agent 2767 | dim_broker 772 | dim_property 891 | dim_date 278


/* =====================================================================
   STEP 2: اضافة 5 اعمدة مفاتيح في جدول الاعلانات (لو مش موجودة)
   ===================================================================== */
IF COL_LENGTH(N'dbo.fact_listings', N'location_key') IS NULL ALTER TABLE dbo.fact_listings ADD location_key INT NULL;
IF COL_LENGTH(N'dbo.fact_listings', N'agent_key')    IS NULL ALTER TABLE dbo.fact_listings ADD agent_key    INT NULL;
IF COL_LENGTH(N'dbo.fact_listings', N'broker_key')   IS NULL ALTER TABLE dbo.fact_listings ADD broker_key   INT NULL;
IF COL_LENGTH(N'dbo.fact_listings', N'property_key') IS NULL ALTER TABLE dbo.fact_listings ADD property_key INT NULL;
IF COL_LENGTH(N'dbo.fact_listings', N'date_key')     IS NULL ALTER TABLE dbo.fact_listings ADD date_key     INT NULL;
GO


/* =====================================================================
   STEP 3: تعبئة المفاتيح
   بنطابق قيم كل اعلان مع جدول البعد ونكتب رقم المفتاح.
   WHERE معناها: عدّل بس الصفوف اللي لسه فيها مفتاح فاضي
   (على القاعدة الحالية هيقول 0 rows affected وده طبيعي).
   ===================================================================== */
UPDATE f SET
    f.location_key = l.location_key,
    f.agent_key    = a.agent_key,
    f.broker_key   = b.broker_key,
    f.property_key = p.property_key,
    f.date_key     = YEAR(f.listed_date)*10000 + MONTH(f.listed_date)*100 + DAY(f.listed_date)
FROM dbo.fact_listings f
JOIN dbo.dim_location l ON l.city = f.city AND l.town = f.town AND l.district = f.district AND l.subdistrict = f.subdistrict
JOIN dbo.dim_agent    a ON a.agent_id = f.agent_id
JOIN dbo.dim_broker   b ON b.broker_id = f.broker_id
JOIN dbo.dim_property p ON p.property_type = f.property_type AND p.completion_status = f.completion_status
                       AND p.furnished = f.furnished AND p.payment_method = f.payment_method AND p.listing_level = f.listing_level
WHERE f.location_key IS NULL OR f.agent_key IS NULL OR f.broker_key IS NULL
   OR f.property_key IS NULL OR f.date_key IS NULL;
GO


/* =====================================================================
   STEP 4: ربط الجداول (8 Foreign Keys)
   كل ربط بيتعمل بس لو مش موجود. معنى الربط: اي مفتاح في الجدول الابن
   لازم يكون موجود في الجدول الاب (يعني مفيش اعلان بمنطقة مش موجودة).
   ===================================================================== */

-- 3 روابط: جداول التوقعات ← جدول الاعلانات
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_predictions_listings')
    ALTER TABLE dbo.fact_predictions ADD CONSTRAINT FK_predictions_listings
        FOREIGN KEY (listing_key) REFERENCES dbo.fact_listings(listing_key);

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_rent_predictions_listings')
    ALTER TABLE dbo.fact_rent_predictions ADD CONSTRAINT FK_rent_predictions_listings
        FOREIGN KEY (listing_key) REFERENCES dbo.fact_listings(listing_key);

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_rent_estimate_listings')
    ALTER TABLE dbo.fact_rent_estimate ADD CONSTRAINT FK_rent_estimate_listings
        FOREIGN KEY (listing_key) REFERENCES dbo.fact_listings(listing_key);

-- 5 روابط: جدول الاعلانات ← الابعاد الخمسة
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_listings_location')
    ALTER TABLE dbo.fact_listings ADD CONSTRAINT FK_listings_location
        FOREIGN KEY (location_key) REFERENCES dbo.dim_location(location_key);

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_listings_agent')
    ALTER TABLE dbo.fact_listings ADD CONSTRAINT FK_listings_agent
        FOREIGN KEY (agent_key) REFERENCES dbo.dim_agent(agent_key);

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_listings_broker')
    ALTER TABLE dbo.fact_listings ADD CONSTRAINT FK_listings_broker
        FOREIGN KEY (broker_key) REFERENCES dbo.dim_broker(broker_key);

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_listings_property')
    ALTER TABLE dbo.fact_listings ADD CONSTRAINT FK_listings_property
        FOREIGN KEY (property_key) REFERENCES dbo.dim_property(property_key);

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_listings_date')
    ALTER TABLE dbo.fact_listings ADD CONSTRAINT FK_listings_date
        FOREIGN KEY (date_key) REFERENCES dbo.dim_date(date_key);
GO


/* =====================================================================
   STEP 5: الـ View اسمها vw_listings_full (اللي Power BI بيقرا منها)
   View = جدول واحد مسطح بيجمع الاعلانات + كل التوقعات (من غير ما يخزن داتا تانية)
   CREATE OR ALTER = يعملها لو مش موجودة، ويحدّثها لو موجودة (من غير ايرور)
   l = الاعلانات | p = توقعات البيع | r = توقعات الايجار | e = الايجار المقدر والعائد
   LEFT JOIN = الاعلان يفضل ظاهر حتى لو ملوش توقع (الايجار ملوش توقع بيع وبالعكس)
   ===================================================================== */
CREATE OR ALTER VIEW dbo.vw_listings_full AS
SELECT
    l.*,
    CAST(l.listed_date AS date) AS listed_day,           -- تاريخ الاعلان من غير ساعة
    p.predicted_price, p.price_gap_pct, p.valuation,     -- السعر المتوقع والفرق وحكم الموديل
    r.predicted_rent, r.rent_gap_pct,                    -- الايجار المتوقع والفرق
    e.estimated_monthly_rent, e.annual_yield_pct         -- الايجار الشهري المقدر والعائد السنوي
FROM dbo.fact_listings l
LEFT JOIN dbo.fact_predictions      p ON p.listing_key = l.listing_key
LEFT JOIN dbo.fact_rent_predictions r ON r.listing_key = l.listing_key
LEFT JOIN dbo.fact_rent_estimate    e ON e.listing_key = l.listing_key;
GO

-- الـ View بتستخدم l.* وجدول الاعلانات فيه اعمدة مفاتيح، فنحدّثها عشان الاعمدة ما تتزحش
EXEC sp_refreshview N'dbo.vw_listings_full';
GO


/* =====================================================================
   STEP 6: فحوصات النهاية (كلها SELECT: بتقرا بس ومش بتغير حاجة)
   النتايج هتظهر في تبويبات Results. شوف الارقام المتوقعة جنب كل واحد.
   ===================================================================== */

-- (1) عدد صفوف كل جدول
-- المتوقع: 36283 / 18231 / 18052 / 18231 / 15 / 1637 / 2767 / 772 / 891 / 278
SELECT 'fact_listings' AS tbl, COUNT(*) AS n FROM dbo.fact_listings
UNION ALL SELECT 'fact_predictions',      COUNT(*) FROM dbo.fact_predictions
UNION ALL SELECT 'fact_rent_predictions', COUNT(*) FROM dbo.fact_rent_predictions
UNION ALL SELECT 'fact_rent_estimate',    COUNT(*) FROM dbo.fact_rent_estimate
UNION ALL SELECT 'feature_importance',    COUNT(*) FROM dbo.feature_importance
UNION ALL SELECT 'dim_location', COUNT(*) FROM dbo.dim_location
UNION ALL SELECT 'dim_agent',    COUNT(*) FROM dbo.dim_agent
UNION ALL SELECT 'dim_broker',   COUNT(*) FROM dbo.dim_broker
UNION ALL SELECT 'dim_property', COUNT(*) FROM dbo.dim_property
UNION ALL SELECT 'dim_date',     COUNT(*) FROM dbo.dim_date;

-- (2) المفاتيح الخمسة معبّية في كل الصفوف: كل الارقام لازم = 36283
SELECT COUNT(*) AS total, COUNT(location_key) AS loc, COUNT(agent_key) AS ag,
       COUNT(broker_key) AS br, COUNT(property_key) AS pr, COUNT(date_key) AS dt
FROM dbo.fact_listings;

-- (3) الـ Foreign Keys: لازم 8 صفوف
SELECT fk.name AS foreign_key,
       OBJECT_NAME(fk.parent_object_id)     AS child_table,
       OBJECT_NAME(fk.referenced_object_id) AS parent_table
FROM sys.foreign_keys fk
ORDER BY parent_table, child_table;

-- (4) الـ View: الاجمالي 36283. بيع: 18231 ليهم توقع سعر. ايجار: 18052 ليهم توقع ايجار
SELECT category, COUNT(*) AS n, COUNT(predicted_price) AS with_sale_pred,
       COUNT(predicted_rent) AS with_rent_pred, COUNT(annual_yield_pct) AS with_yield
FROM dbo.vw_listings_full GROUP BY category;

-- (5) اول 3 اعلانات. الصف الاول لازم يبقى:
-- 24500000 | 16725158 | 0.4649 | Overpriced | 99572 | 4.88 | 2026-03-03
SELECT TOP 3 listing_key, price_EGP, predicted_price, price_gap_pct, valuation,
       estimated_monthly_rent, annual_yield_pct, listed_day
FROM dbo.vw_listings_full ORDER BY listing_key;


/* =====================================================================
   النسخة الاحتياطية (Backup): ما بتتشغلش تلقائي عشان صلاحيات الفولدر ممكن تعمل ايرور
   الاسهل: كليك يمين على PropertyDB > Tasks > Back Up... > Full > OK
   وتنسخ ملف .bak بعد كده في C:\PropertyProject

   كود تحميل داتا جديدة: موجود في ملف لوحده اسمه 05_incremental_load.sql
   (عشان ما يعملش ايرور هنا، لأنه محتاج جداول مؤقتة stg_ مش موجودة دلوقتي)
   ===================================================================== */
