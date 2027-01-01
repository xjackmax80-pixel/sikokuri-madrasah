# SIKOKURI

**Sistem Informasi Perencanaan Kokurikuler Madrasah untuk RA dan MI**

## Aplikasi

- Situs utama: https://xjackmax80-pixel.github.io/sikokuri-madrasah/
- SIKOKURI v1.0 (akun dan ruang kerja): https://xjackmax80-pixel.github.io/sikokuri-madrasah/v1/

## Status pembangunan

### Prototipe awal
- Form identitas, dimensi profil lulusan, tema, tujuan, waktu, pelaksanaan, asesmen, dan pratinjau.
- Simulasi mode bantuan otomatis dan bertahap.
- Simulasi alur guru, kepala madrasah, dan pengawas.
- Penyimpanan lokal browser.

### Fondasi v1.0
- Halaman pendaftaran dan login menggunakan Supabase Auth setelah konfigurasi proyek.
- Ruang kerja multi-madrasah dengan peran guru, kepala madrasah, dan pengawas.
- Kode undangan sekali pakai untuk bergabung pada madrasah.
- Penyimpanan dokumen perencanaan pada PostgreSQL Supabase.
- Pengajuan guru, persetujuan/revisi kepala madrasah, dan catatan pembinaan pengawas.
- Pemisahan akses antarmadrasah menggunakan PostgreSQL Row Level Security (RLS).

## Langkah aktivasi backend

1. Buat proyek Supabase.
2. Jalankan SQL dari `supabase/schema.sql` di SQL Editor.
3. Atur Site URL dan Redirect URL sesuai petunjuk di `docs/setup-supabase.md`.
4. Masukkan Project URL dan Publishable key pada halaman SIKOKURI v1.

Panduan lengkap: [docs/setup-supabase.md](docs/setup-supabase.md).

## Batasan dan keamanan

- Backend belum aktif sampai proyek Supabase milik operator dikonfigurasi.
- Frontend hanya boleh menggunakan Supabase Publishable key (atau legacy anon key), bukan Secret/service_role key.
- Semua tabel yang diakses dari browser harus dilindungi RLS. Kebijakan dalam schema SQL membatasi akses data berdasarkan keanggotaan dan peran.
- Mode AI belum terhubung dengan model AI; usulan dalam prototipe awal berbasis templat.
- Sebelum penggunaan luas, uji isolasi data antarmadrasah dengan akun terpisah, tambahkan pemulihan kata sandi, pencadangan, pemantauan, audit dan prosedur dukungan.
- Jangan masukkan data pribadi atau sensitif peserta didik pada fase uji coba.

## Penerbitan

GitHub Pages diterbitkan otomatis oleh workflow `.github/workflows/pages.yml` ketika ada perubahan pada branch `main`.
