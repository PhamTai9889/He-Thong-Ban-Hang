-- =========================
-- 0. XÓA DATABASE NẾU TỒN TẠI
-- =========================
USE master;
GO

IF EXISTS (SELECT * FROM sys.databases WHERE name = 'HeThongBanHang')
BEGIN
    ALTER DATABASE HeThongBanHang SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE HeThongBanHang;
END
GO

CREATE DATABASE HeThongBanHang;
GO

USE HeThongBanHang;
GO

-- =========================
-- 1. TẠO BẢNG
-- =========================
CREATE TABLE KhachHang (
    MaKhachHang INT PRIMARY KEY,
    TenKhachHang NVARCHAR(100) NOT NULL,
    DiaChi NVARCHAR(200),
    SoDienThoai NVARCHAR(15),
    NgayTao DATETIME DEFAULT GETDATE(),
    NguoiTao NVARCHAR(100) DEFAULT SYSTEM_USER
);
GO

CREATE TABLE SanPham (
    MaSanPham INT PRIMARY KEY,
    TenSanPham NVARCHAR(100) NOT NULL,
    DonGia DECIMAL(18,2) CHECK (DonGia >= 0),
    SoLuongTonKho INT CHECK (SoLuongTonKho >= 0),
    TrangThai BIT DEFAULT 1,
    NgayTao DATETIME DEFAULT GETDATE()
);
GO

CREATE TABLE NhanVien (
    MaNhanVien INT PRIMARY KEY,
    TenNhanVien NVARCHAR(100) NOT NULL,
    ViTriCongViec NVARCHAR(50),
    Email NVARCHAR(100),
    NgayTao DATETIME DEFAULT GETDATE()
);
GO

CREATE TABLE DonHang (
    MaDonHang INT PRIMARY KEY,
    MaKhachHang INT FOREIGN KEY REFERENCES KhachHang(MaKhachHang),
    MaNhanVien INT FOREIGN KEY REFERENCES NhanVien(MaNhanVien),
    NgayDat DATE DEFAULT GETDATE(),
    TrangThai NVARCHAR(50) DEFAULT N'Chờ xác nhận',
    TongTien DECIMAL(18,2) DEFAULT 0,
    NgayTao DATETIME DEFAULT GETDATE()
);
GO

CREATE TABLE ChiTietDonHang (
    MaChiTiet INT IDENTITY(1,1) PRIMARY KEY,
    MaDonHang INT FOREIGN KEY REFERENCES DonHang(MaDonHang),
    MaSanPham INT FOREIGN KEY REFERENCES SanPham(MaSanPham),
    SoLuong INT CHECK (SoLuong > 0),
    GiaBan DECIMAL(18,2) CHECK (GiaBan >= 0),
    ThanhTien AS (SoLuong * GiaBan),
    NgayTao DATETIME DEFAULT GETDATE()
);
GO

-- =========================
-- 2. TRIGGER KIỂM TRA TỒN KHO
-- =========================
CREATE TRIGGER TRG_ChiTietDonHang_Insert
ON ChiTietDonHang
FOR INSERT
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (
        SELECT 1 
        FROM inserted i
        JOIN SanPham sp ON i.MaSanPham = sp.MaSanPham
        WHERE i.SoLuong > sp.SoLuongTonKho
    )
    BEGIN
        RAISERROR(N'Số lượng sản phẩm trong kho không đủ', 16, 1);
        ROLLBACK TRANSACTION;
        RETURN;
    END;

    UPDATE sp
    SET SoLuongTonKho = SoLuongTonKho - i.SoLuong
    FROM SanPham sp
    JOIN inserted i ON sp.MaSanPham = i.MaSanPham;

    UPDATE d
    SET TongTien = (
        SELECT SUM(SoLuong * GiaBan)
        FROM ChiTietDonHang WHERE MaDonHang = d.MaDonHang
    )
    FROM DonHang d
    JOIN inserted i ON d.MaDonHang = i.MaDonHang;
END;
GO

-- =========================
-- 3. STORED PROCEDURES
-- =========================

-- Thêm đơn hàng
CREATE PROCEDURE sp_ThemDonHang
    @MaDonHang INT,
    @MaKhachHang INT,
    @MaNhanVien INT,
    @DanhSachSanPham NVARCHAR(MAX)
AS
BEGIN
    BEGIN TRY
        BEGIN TRAN;

        INSERT INTO DonHang (MaDonHang, MaKhachHang, MaNhanVien)
        VALUES (@MaDonHang, @MaKhachHang, @MaNhanVien);

        CREATE TABLE #TempSanPham (
            MaSanPham INT,
            SoLuong INT,
            GiaBan DECIMAL(18,2)
        );

        DECLARE @Start INT = 1, @End INT, @Item NVARCHAR(100);

        WHILE @Start <= LEN(@DanhSachSanPham)
        BEGIN
            SET @End = CHARINDEX(';', @DanhSachSanPham, @Start);
            IF @End = 0 SET @End = LEN(@DanhSachSanPham) + 1;

            SET @Item = SUBSTRING(@DanhSachSanPham, @Start, @End - @Start);

            INSERT INTO #TempSanPham
            SELECT 
                CAST(PARSENAME(REPLACE(@Item, ',', '.'), 3) AS INT),
                CAST(PARSENAME(REPLACE(@Item, ',', '.'), 2) AS INT),
                CAST(PARSENAME(REPLACE(@Item, ',', '.'), 1) AS DECIMAL(18,2));

            SET @Start = @End + 1;
        END;

        INSERT INTO ChiTietDonHang (MaDonHang, MaSanPham, SoLuong, GiaBan)
        SELECT @MaDonHang, MaSanPham, SoLuong, GiaBan FROM #TempSanPham;

        DROP TABLE #TempSanPham;

        COMMIT;
    END TRY
    BEGIN CATCH
        IF OBJECT_ID('tempdb..#TempSanPham') IS NOT NULL DROP TABLE #TempSanPham;
        ROLLBACK;
        THROW;
    END CATCH
END;
GO

-- Thống kê doanh thu
CREATE PROCEDURE sp_ThongKeDoanhThu
    @Thang INT, @Nam INT
AS
BEGIN
    SELECT 
        sp.MaSanPham,
        sp.TenSanPham,
        SUM(ct.SoLuong) as TongSoLuongBan,
        SUM(ct.SoLuong * ct.GiaBan) as TongDoanhThu,
        COUNT(DISTINCT ct.MaDonHang) AS TongDonHangBan
    FROM ChiTietDonHang ct
    JOIN DonHang dh ON ct.MaDonHang = dh.MaDonHang
    JOIN SanPham sp ON ct.MaSanPham = sp.MaSanPham
    WHERE MONTH(dh.NgayDat) = @Thang 
      AND YEAR(dh.NgayDat) = @Nam
      AND dh.TrangThai = N'Đã giao'
    GROUP BY sp.MaSanPham, sp.TenSanPham
    ORDER BY TongDoanhThu DESC;
END;
GO

-- Cập nhật tồn kho
CREATE PROCEDURE sp_CapNhatTonKho
    @MaSanPham INT,
    @SoLuongThem INT
AS
BEGIN
    UPDATE SanPham
    SET SoLuongTonKho = SoLuongTonKho + @SoLuongThem
    WHERE MaSanPham = @MaSanPham;

    IF @@ROWCOUNT = 0
        RAISERROR(N'Không tìm thấy sản phẩm', 16, 1);
END;
GO

-- =========================
-- 4. FUNCTIONS
-- =========================

-- Tổng doanh thu theo khách hàng
CREATE FUNCTION fn_TongDoanhThuKhachHang(@MaKhachHang INT)
RETURNS DECIMAL(18,2)
AS
BEGIN
    DECLARE @Tong DECIMAL(18,2);
    SELECT @Tong = SUM(TongTien)
    FROM DonHang
    WHERE MaKhachHang=@MaKhachHang AND TrangThai=N'Đã giao';
    RETURN ISNULL(@Tong,0);
END;
GO

-- Định dạng tiền tệ
CREATE FUNCTION fn_DinhDangTienTe(@SoTien DECIMAL(18,2))
RETURNS NVARCHAR(100)
AS
BEGIN
    RETURN FORMAT(@SoTien,'N0') + ' VND';
END;
GO

-- =========================
-- 5. VIEW (9 VIEW HOÀN CHỈNH)
-- =========================

-- 1. Chi tiết đơn hàng đầy đủ
CREATE VIEW vw_ChiTietDonHangDayDu AS
SELECT 
    dh.MaDonHang,
    kh.TenKhachHang,
    nv.TenNhanVien,
    sp.TenSanPham,
    ct.SoLuong,
    ct.GiaBan,
    ct.ThanhTien,
    dh.NgayDat,
    dh.TrangThai
FROM ChiTietDonHang ct
JOIN DonHang dh ON ct.MaDonHang = dh.MaDonHang
JOIN KhachHang kh ON dh.MaKhachHang = kh.MaKhachHang
JOIN NhanVien nv ON dh.MaNhanVien = nv.MaNhanVien
JOIN SanPham sp ON ct.MaSanPham = sp.MaSanPham;
GO

-- 2. Doanh thu theo sản phẩm
CREATE VIEW vw_DoanhThuSanPham AS
SELECT 
    sp.MaSanPham,
    sp.TenSanPham,
    SUM(ct.SoLuong) AS TongSoLuongBan,
    SUM(ct.SoLuong * ct.GiaBan) AS TongDoanhThu
FROM ChiTietDonHang ct
JOIN DonHang dh ON ct.MaDonHang = dh.MaDonHang
JOIN SanPham sp ON ct.MaSanPham = sp.MaSanPham
WHERE dh.TrangThai = N'Đã giao'
GROUP BY sp.MaSanPham, sp.TenSanPham;
GO

-- 3. Lịch sử mua hàng theo khách
CREATE VIEW vw_LichSuMuaHangKhach AS
SELECT 
    kh.MaKhachHang,
    kh.TenKhachHang,
    dh.MaDonHang,
    dh.NgayDat,
    dh.TrangThai,
    dh.TongTien
FROM DonHang dh
JOIN KhachHang kh ON dh.MaKhachHang = kh.MaKhachHang;
GO

-- 4. Sản phẩm tồn kho thấp
CREATE VIEW vw_SanPhamTonKhoThap AS
SELECT 
    MaSanPham,
    TenSanPham,
    SoLuongTonKho,
    DonGia
FROM SanPham
WHERE SoLuongTonKho < 10;
GO

-- 5. Đơn hàng tổng hợp
CREATE VIEW vw_DonHangTongHop AS
SELECT 
    dh.MaDonHang,
    kh.TenKhachHang,
    nv.TenNhanVien,
    dh.NgayDat,
    dh.TrangThai,
    dh.TongTien
FROM DonHang dh
JOIN KhachHang kh ON dh.MaKhachHang = kh.MaKhachHang
JOIN NhanVien nv ON dh.MaNhanVien = nv.MaNhanVien;
GO

-- 6. Doanh thu theo tháng
CREATE VIEW vw_DoanhThuTheoThang AS
SELECT 
    YEAR(dh.NgayDat) AS Nam,
    MONTH(dh.NgayDat) AS Thang,
    SUM(dh.TongTien) AS TongDoanhThu,
    COUNT(*) AS TongDonHang
FROM DonHang dh
WHERE dh.TrangThai = N'Đã giao'
GROUP BY YEAR(dh.NgayDat), MONTH(dh.NgayDat);
GO

-- 7. Top 10 sản phẩm bán chạy
CREATE VIEW vw_Top10SanPhamBanChay AS
SELECT TOP 10
    sp.MaSanPham,
    sp.TenSanPham,
    SUM(ct.SoLuong) AS TongSoLuongBan,
    SUM(ct.SoLuong * ct.GiaBan) AS TongDoanhThu
FROM ChiTietDonHang ct
JOIN DonHang dh ON ct.MaDonHang = dh.MaDonHang
JOIN SanPham sp ON ct.MaSanPham = sp.MaSanPham
WHERE dh.TrangThai = N'Đã giao'
GROUP BY sp.MaSanPham, sp.TenSanPham
ORDER BY TongSoLuongBan DESC;
GO

-- 8. Khách hàng VIP
CREATE VIEW vw_KhachHangVIP AS
SELECT 
    kh.MaKhachHang,
    kh.TenKhachHang,
    kh.SoDienThoai,
    SUM(dh.TongTien) AS TongChiTieu
FROM DonHang dh
JOIN KhachHang kh ON dh.MaKhachHang = kh.MaKhachHang
WHERE dh.TrangThai = N'Đã giao'
GROUP BY kh.MaKhachHang, kh.TenKhachHang, kh.SoDienThoai
HAVING SUM(dh.TongTien) >= 50000000;
GO

-- 9. Doanh thu theo nhân viên
CREATE VIEW vw_DoanhThuTheoNhanVien AS
SELECT 
    nv.MaNhanVien,
    nv.TenNhanVien,
    COUNT(dh.MaDonHang) AS TongDonHang,
    SUM(dh.TongTien) AS TongDoanhThu
FROM DonHang dh
JOIN NhanVien nv ON dh.MaNhanVien = nv.MaNhanVien
WHERE dh.TrangThai = N'Đã giao'
GROUP BY nv.MaNhanVien, nv.TenNhanVien;
GO

-- =========================
-- 6. DỮ LIỆU MẪU
-- =========================
INSERT INTO KhachHang VALUES
(1, N'Trần Văn An', N'Hà Nội', '0901234567', DEFAULT, DEFAULT),
(2, N'Nguyễn Thị Bình', N'TP.HCM', '0912345678', DEFAULT, DEFAULT),
(3, N'Lê Hoàng Nam', N'Đà Nẵng', '0923456789', DEFAULT, DEFAULT);
GO

INSERT INTO NhanVien VALUES
(1, N'Nguyễn Văn A', N'Nhân viên bán hàng', 'nva@company.com', DEFAULT),
(2, N'Trần Thị B', N'Quản lý kho', 'ttb@company.com', DEFAULT);
GO

INSERT INTO SanPham VALUES
(101, N'Laptop Dell XPS', 25000000, 50, DEFAULT, DEFAULT),
(102, N'iPhone 14 Pro', 28000000, 30, DEFAULT, DEFAULT);
GO

INSERT INTO DonHang (MaDonHang, MaKhachHang, MaNhanVien, NgayDat, TrangThai)
VALUES
(1,1,1,'2024-01-15',N'Đã giao'),
(2,2,2,'2024-01-16',N'Đang xử lý');
GO

INSERT INTO ChiTietDonHang (MaDonHang, MaSanPham, SoLuong, GiaBan)
VALUES
(1,101,1,25000000),
(1,102,2,28000000),
(2,102,1,28000000);
GO

-- =========================
-- 7. KIỂM TRA
-- =========================
SELECT * FROM DonHang;
SELECT * FROM ChiTietDonHang;
SELECT * FROM vw_DonHangTongHop;
SELECT * FROM vw_ChiTietDonHangDayDu;
SELECT * FROM vw_DoanhThuSanPham;
SELECT * FROM vw_DoanhThuTheoThang;
SELECT * FROM vw_KhachHangVIP;
GO
