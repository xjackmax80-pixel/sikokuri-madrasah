# SIKOKURI

**Sistem Informasi Perencanaan Kokurikuler Madrasah**

Prototipe web untuk membantu guru RA dan MI menyusun perencanaan kokurikuler, meninjau rancangan, serta mensimulasikan alur pengesahan guru, kepala madrasah, dan catatan pembinaan pengawas.

## Fitur prototipe

- Form identitas madrasah RA/MI.
- Delapan dimensi profil lulusan, tema Panca Cinta, dan bentuk kegiatan.
- Penyusunan tujuan, waktu, pelaksanaan, asesmen, dan tindak lanjut.
- Mode bantuan otomatis dan bertahap berbasis templat.
- Pratinjau, cetak/simpan PDF melalui browser, dan unduh dokumen Word sederhana.
- Simulasi pengajuan guru, persetujuan kepala madrasah, dan catatan pembinaan pengawas.

## Batasan penting

- Mode otomatis dan bertahap saat ini **belum terhubung ke model AI**; usulan disusun dengan templat JavaScript di browser.
- Penyimpanan draf memakai `localStorage`, sehingga hanya tersimpan di browser/perangkat yang digunakan.
- Alur pengesahan merupakan simulasi pada satu perangkat; belum ada login, role-based access, notifikasi, tanda tangan digital, atau sinkronisasi antar pengguna.
- Jangan masukkan data pribadi atau sensitif peserta didik.

## GitHub Pages

Repository ini memiliki workflow di `.github/workflows/pages.yml` untuk menerbitkan situs secara otomatis ketika ada perubahan pada branch `main`.

Untuk mengaktifkan publikasi pertama kali:

1. Buka **Settings** pada repository.
2. Pilih **Pages** di menu samping.
3. Pada **Build and deployment**, pilih **GitHub Actions** sebagai Source.
4. Buka tab **Actions** dan pastikan workflow **Deploy SIKOKURI to GitHub Pages** berjalan.

Alamat situs yang diharapkan: `https://xjackmax80-pixel.github.io/sikokuri-madrasah/`.

## Pengembangan berikutnya

Layanan multi-madrasah memerlukan backend, autentikasi, database pusat, otorisasi guru/kepala/pengawas, penyimpanan dokumen, pencadangan, audit trail, dan layanan AI yang diamankan di sisi server. GitHub Pages hanya meng-host versi frontend statis.
