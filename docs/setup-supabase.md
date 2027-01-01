# Menyiapkan Supabase untuk SIKOKURI v1.0

Panduan ini dilakukan oleh pemilik proyek satu kali sebelum akun madrasah dapat digunakan.

## 1. Buat proyek Supabase

1. Buka https://supabase.com/dashboard dan masuk/daftar.
2. Buat organisasi atau pilih organisasi yang sudah ada.
3. Klik **New project**.
4. Nama proyek: **sikokuri-madrasah**.
5. Buat database password yang kuat dan simpan di password manager.
6. Pilih region yang dekat dengan pengguna Indonesia bila tersedia.
7. Tunggu sampai proyek siap.

## 2. Siapkan database

1. Buka proyek Supabase.
2. Pilih **SQL Editor**.
3. Klik **New query**.
4. Buka file `supabase/schema.sql` di repository ini.
5. Salin seluruh isinya, tempel ke SQL Editor, lalu tekan **Run**.
6. Pastikan query selesai tanpa error.

Script tersebut membuat tabel profil, madrasah, anggota madrasah, undangan, dokumen perencanaan, serta riwayat aktivitas. Row Level Security (RLS) diterapkan untuk membatasi data setiap madrasah.

## 3. Ambil konfigurasi browser

Buka **Project Settings → API Keys** atau panel **Connect** proyek.

Salin dua nilai berikut:
- **Project URL**
- **Publishable key** (format baru biasanya diawali `sb_publishable_`) atau legacy anon key jika dashboard hanya menampilkan itu.

Masukkan kedua nilai tersebut pada layar konfigurasi aplikasi SIKOKURI v1.

**Jangan pernah masukkan Secret key atau service_role key ke browser, GitHub, atau chat.** Kunci tersebut melewati perlindungan RLS dan hanya boleh digunakan pada server. Publishable key boleh berada di browser, tetapi seluruh tabel yang terekspos tetap harus dilindungi oleh RLS.

## 4. Atur Auth

Pada **Authentication → URL Configuration**:
- Site URL: `https://xjackmax80-pixel.github.io/sikokuri-madrasah/`
- Tambahkan Redirect URL: `https://xjackmax80-pixel.github.io/sikokuri-madrasah/v1/`

Pada **Authentication → Providers → Email**, pastikan Email provider aktif. Bila konfirmasi email diaktifkan, pengguna harus membuka tautan konfirmasi yang dikirim Supabase sebelum masuk.

Untuk uji coba awal, jangan nonaktifkan perlindungan email hanya demi mempercepat pendaftaran.

## 5. Cara memulai akun

1. Buka aplikasi SIKOKURI v1.
2. Masukkan Project URL dan Publishable key.
3. Buat akun dengan email yang dapat diakses dan kata sandi yang kuat.
4. Masuk setelah pendaftaran/konfirmasi email.
5. Pengguna pertama yang membuat ruang madrasah akan menjadi Kepala Madrasah (head) pada madrasah baru itu.
6. Kepala membuat kode undangan untuk guru atau pengawas.
7. Pengguna lain mendaftar dengan akun masing-masing, lalu memasukkan kode undangan yang sesuai.

Peran dari kode undangan:
- Guru: dapat menyusun dan mengajukan dokumen.
- Pengawas: dapat membaca dokumen madrasah yang diikuti dan memberi catatan pembinaan.
- Kepala madrasah: dapat memeriksa serta menyetujui atau mengembalikan dokumen untuk revisi.

## 6. Batasan dan pemeriksaan sebelum pemakaian luas

Versi ini adalah fondasi awal, bukan sistem nasional siap produksi. Sebelum mengundang banyak madrasah:
- Uji pendaftaran, konfirmasi email, login, logout, dan pemulihan kata sandi.
- Uji bahwa akun dari Madrasah A tidak dapat membaca Madrasah B.
- Uji peran guru, kepala, dan pengawas dengan akun terpisah.
- Tambahkan pencadangan, pemantauan, audit, batas penggunaan, dan prosedur pemulihan.
- Tinjau kebijakan privasi, perlindungan data anak, dan ketentuan penyimpanan data.
- Hindari memasukkan data pribadi peserta didik dalam uji coba ini.

## Keamanan

Aplikasi browser menggunakan Supabase publishable key dengan RLS. Tidak ada service role key di berkas frontend. Fungsi database yang mengubah status dokumen memverifikasi peran dan keanggotaan di sisi database.
