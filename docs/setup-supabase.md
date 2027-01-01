# Panduan aktivasi SIKOKURI v1.0

Proyek Supabase untuk SIKOKURI sudah dibuat dan database awalnya sudah dipasang.

- Project: `sikokuri-madrasah`
- Region: Singapore (`ap-southeast-1`)
- Project URL: `https://fmrzlprentdpehjgembm.supabase.co`
- Aplikasi: https://xjackmax80-pixel.github.io/sikokuri-madrasah/v1/

Halaman aplikasi sudah dihubungkan menggunakan **Publishable key**. Kunci tersebut memang dirancang untuk digunakan di browser; akses data tetap dibatasi oleh Row Level Security (RLS). Tidak ada Secret key atau `service_role` key di frontend.

## Pemilihan peran dan aturan akun

Halaman **Masuk** hanya meminta email dan kata sandi. Pilihan peran tidak ditampilkan ketika login.

Ketika pengguna membuka tab **Daftar akun**, formulir menampilkan pilihan **Kepala Madrasah**, **Guru**, atau **Pengawas Madrasah** terlebih dahulu, kemudian kolom nama lengkap, email, dan kata sandi. Peran dicatat pada saat pendaftaran dan tidak dapat diganti setelah login. Ruang kerja tidak menampilkan tombol ganti peran.

- **Kepala Madrasah**: membuat ruang madrasah; akun menjadi Kepala Madrasah pada ruang tersebut.
- **Guru**: setelah email diverifikasi, bergabung dengan kode undangan Guru dari Kepala Madrasah.
- **Pengawas Madrasah**: setelah email diverifikasi, menunggu pengesahan satu kali dari pengelola sistem SIKOKURI. Pengawas yang disahkan memiliki akses lintas madrasah dan tidak memerlukan kode undangan dari setiap sekolah.

Verifikasi email membuktikan kepemilikan alamat email, bukan jabatan. Karena itu, pilihan Pengawas tidak langsung memberi akses pusat. Akun Pengawas harus disahkan oleh pengelola SIKOKURI. Setelah disahkan, hak Pengawas tercatat pada tabel internal dan dapat mengakses daftar madrasah, dokumen kokurikuler, anggota, serta memberi catatan pembinaan.

Akun pemilik proyek pertama ditetapkan sebagai pengelola sistem untuk mengesahkan pendaftar Pengawas. Kewenangan ini terpisah dari peran utamanya di madrasah. Pengelola melihat antrean pada panel **Persetujuan Pengawas SIKOKURI** setelah login.

## Alur registrasi berdasarkan peran

1. Pengguna membuka tab **Daftar akun**.
2. Pengguna memilih **Kepala Madrasah**, **Guru**, atau **Pengawas Madrasah** di dalam formulir pendaftaran.
3. Pengguna mengisi nama lengkap, email aktif, dan kata sandi, lalu mengirim pendaftaran.
3. SIKOKURI menyimpan pilihan jalur pendaftaran dan mengirim email verifikasi.
4. Pengguna membuka email dan mengeklik tautan verifikasi.
5. Setelah kembali ke SIKOKURI, aplikasi menampilkan pemberitahuan bahwa email telah diverifikasi dan meminta pengguna **login secara manual**.
6. Setelah login, sistem melanjutkan ke proses aktivasi sesuai jalur:
   - **Kepala Madrasah**: mengisi identitas dan membuat ruang madrasah. Akun kemudian menjadi Kepala Madrasah pada ruang tersebut.
   - **Guru**: memasukkan kode undangan Guru dari Kepala Madrasah. Setelah kode valid, keanggotaan Guru diaktifkan.
   - **Pengawas Madrasah**: menunggu pengesahan satu kali dari pengelola SIKOKURI. Setelah disahkan, akses lintas madrasah diaktifkan tanpa kode undangan sekolah.

Pilihan peran saat pendaftaran dicatat pada tabel internal `private.registration_intents`. Metadata akun hanya membantu aplikasi menampilkan alur. Keputusan hak akses tetap dibuat oleh database berdasarkan catatan internal, status verifikasi email, dan pengesahan Pengawas atau kode undangan Guru. Karena itu, memilih Guru tidak dapat digunakan untuk membuat ruang Kepala Madrasah, dan sebaliknya.

## 1. Langkah yang masih perlu dilakukan pemilik proyek

Buka Supabase Dashboard dan pilih proyek **sikokuri-madrasah**.

Di menu **Authentication → URL Configuration**, atur:

- **Site URL**: `https://xjackmax80-pixel.github.io/sikokuri-madrasah/`
- **Redirect URLs**: tambahkan `https://xjackmax80-pixel.github.io/sikokuri-madrasah/v1/`

Di menu **Authentication → Providers → Email**, pastikan penyedia Email aktif. Untuk uji coba, biarkan konfirmasi email tetap aktif agar akun diverifikasi melalui alamat email yang benar-benar dapat diakses.

## 2. Membuat akun pertama

1. Buka aplikasi SIKOKURI v1 melalui tautan di atas.
2. Pilih jalur peran terlebih dahulu pada halaman awal.
3. Pilih **Daftar akun**, lalu isi nama lengkap, email aktif, dan kata sandi minimal 8 karakter.
4. Buka email dan klik tautan konfirmasi dari Supabase.
5. Kembali ke SIKOKURI. Aplikasi akan menyatakan email berhasil diverifikasi dan meminta pengguna login secara manual.
6. Pilih **Masuk** dan gunakan email serta kata sandi yang sudah didaftarkan.
7. Lanjutkan aktivasi sesuai peran: Kepala Madrasah membuat ruang madrasah; Guru dan Pengawas memasukkan kode undangan masing-masing.

## 3. Mengundang guru dan pengawas

Kepala Madrasah membuka tab **Anggota & undangan**, lalu membuat kode satu kali pakai untuk Guru. Pengawas tidak diundang per madrasah. Pendaftar Pengawas yang telah memverifikasi email masuk ke antrean pengesahan pusat. Setelah disahkan, ia memperoleh akses lintas madrasah.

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
