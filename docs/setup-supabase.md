# Panduan aktivasi SIKOKURI v1.0

Proyek Supabase untuk SIKOKURI sudah dibuat dan database awalnya sudah dipasang.

- Project: `sikokuri-madrasah`
- Region: Singapore (`ap-southeast-1`)
- Project URL: `https://fmrzlprentdpehjgembm.supabase.co`
- Aplikasi: https://xjackmax80-pixel.github.io/sikokuri-madrasah/v1/

Halaman aplikasi sudah dihubungkan menggunakan **Publishable key**. Kunci tersebut memang dirancang untuk digunakan di browser; akses data tetap dibatasi oleh Row Level Security (RLS). Tidak ada Secret key atau `service_role` key di frontend.

## Memilih peran sebelum masuk atau mendaftar

Pada halaman pertama **Akses pengguna**, pengunjung memilih salah satu jalur terlebih dahulu: **Kepala Madrasah**, **Guru**, atau **Pengawas Madrasah**. Setelah memilih, pengguna baru dapat memilih **Masuk** atau **Daftar akun**. Pilihan peran disimpan pada browser supaya tetap terbawa ketika pengguna membuka tautan konfirmasi email. Tombol **Ganti peran** tersedia bila pengguna salah memilih.

Pilihan ini hanya menentukan alur aplikasi. Pilihan peran tidak otomatis memberi hak akses:
- Kepala Madrasah mendapat peran pada madrasah yang dibuatnya.
- Guru harus menggunakan kode undangan Guru.
- Pengawas harus menggunakan kode undangan Pengawas.
- Database menolak kode undangan yang tidak cocok dengan peran yang dipilih.

## 1. Langkah yang masih perlu dilakukan pemilik proyek

Buka Supabase Dashboard dan pilih proyek **sikokuri-madrasah**.

Di menu **Authentication → URL Configuration**, atur:

- **Site URL**: `https://xjackmax80-pixel.github.io/sikokuri-madrasah/`
- **Redirect URLs**: tambahkan `https://xjackmax80-pixel.github.io/sikokuri-madrasah/v1/`

Di menu **Authentication → Providers → Email**, pastikan penyedia Email aktif. Untuk uji coba, biarkan konfirmasi email tetap aktif agar akun diverifikasi melalui alamat email yang benar-benar dapat diakses.

## 2. Membuat akun pertama

1. Buka aplikasi SIKOKURI v1 melalui tautan di atas.
2. Pilih jalur peran terlebih dahulu pada halaman awal.
3. Pilih **Daftar akun**.
4. Isi nama lengkap, email aktif, dan kata sandi minimal 8 karakter.
5. Periksa email dan ikuti tautan konfirmasi dari Supabase bila diminta.
6. Kembali ke aplikasi melalui tautan yang sama. Pilihan jalur tetap tersimpan pada browser.
7. Masuk dengan email dan kata sandi yang sudah didaftarkan.
8. Bila memilih jalur Kepala Madrasah, buat ruang madrasah dengan nama dan jenjang RA atau MI. Akun pembuat otomatis menjadi **Kepala Madrasah**. Bila memilih Guru atau Pengawas, masukkan kode undangan yang sesuai.

## 3. Mengundang guru dan pengawas

Kepala Madrasah membuka tab **Anggota & undangan**, memilih peran Guru atau Pengawas, lalu membuat kode undangan. Kode bersifat satu kali pakai dan berlaku sesuai pilihan masa berlakunya.

Guru dan pengawas harus membuat akun masing-masing, masuk, lalu menggunakan kode undangan pada bagian **Gabung dengan undangan**.

Hak akses awal:
- **Guru**: menyusun, menyimpan, dan mengajukan draf perencanaan.
- **Kepala Madrasah**: membuat undangan serta menyetujui atau mengembalikan dokumen untuk revisi.
- **Pengawas**: membaca dokumen madrasah yang diikuti dan menambahkan catatan pembinaan.

## 4. Struktur database dan keamanan

File `supabase/schema.sql` adalah salinan skema database yang dipasang pada proyek. Database memiliki tabel profil, madrasah, keanggotaan, undangan, dokumen kokurikuler, dan riwayat aktivitas.

Semua tabel aplikasi mengaktifkan RLS. Operasi khusus dilakukan melalui fungsi database yang memeriksa identitas akun serta peran/keanggotaan. Fungsi internal pemeriksa keanggotaan ditempatkan pada skema `private`, tidak untuk dipanggil melalui API browser. Beberapa endpoint tindakan di skema `public` sengaja dapat dipanggil oleh pengguna yang sudah login; fungsi-fungsi tersebut melakukan validasi peran dan ruang madrasah di database.

**Jangan pernah menaruh Secret key atau `service_role` key di browser, GitHub, atau chat.** Publishable key dapat berada di sisi browser, tetapi bukan pengganti RLS.

## 5. Pengujian sebelum digunakan lebih luas

Lakukan uji bertahap menggunakan akun terpisah:
- Pendaftaran, konfirmasi email, login, logout, dan pemulihan kata sandi.
- Satu akun Kepala Madrasah, satu Guru, dan satu Pengawas.
- Pengajuan draf, persetujuan, pengembalian untuk revisi, dan catatan pengawas.
- Pemisahan data: akun dari Madrasah A tidak boleh membaca atau mengubah data Madrasah B.
- Pastikan kode undangan hanya dapat digunakan satu kali.

Versi ini masih merupakan fondasi uji coba, belum layanan nasional siap produksi. Tambahkan pencadangan, pemantauan, audit, kebijakan privasi, dan prosedur pengelolaan data sebelum peluncuran luas. Hindari memasukkan data pribadi peserta didik dalam tahap uji coba.
