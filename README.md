# BeamNG.drive Universal Anti-Lag System (ALS)

BeamNG.drive (v0.40+) için oyun dosyalarına dokunmadan çalışan, hem stok hem de modlu **tüm turboşarjlı benzinli ve dizel araçlarda** tam **Anti-Lag (ALS) + 2-Step Launch Control + Rolling Anti-Lag**, **atmosferik (turbosuz) ve süperşarjlı araçlarda ise 2-Step Launch Control** sunan evrensel mod.

## Özellikler
- **Evrensel Turbo Desteği & Harici ECU Uyumu**:
  - Fabrika çıkışı `maxAntilagPower` veya `antiLag` kontrolcüsü olmayan standart ve modlu turbo araçlarda her turbonun kendi `pressurePSI` eğrisini, `wastegate` basıncını, atalet (`inertia`), geri-basınç ve sürtünme katsayılarını okuyarak otomatik kalibrasyon yapar.
  - Harici ECU / Stage tuner modlarının yaptığı turbo değişikliklerini ve vitese göre boost (`wastegateStart` tablosu) limitlerini algılayıp ayarlarını bozmadan ALS gücünü otomatik olarak yeniden kalibre eder.
- **Kararlı Tam Spool (Anti-Surge & BOV Kilidi)**:
  - Turbo şaft denkleminin analitik feedforward modeli + kapalı döngü PID düzeltmesi ve aktif ALS/2-Step süresince yerel BOV kilidi sayesinde tam dolum sonrası basınç düşmesi veya doldur-boşalt (surge) dalgalanması yaşanmaz.
- **Gaza Orantılı Boost & %20 Alt Ölü Bölge (`U` / `Shift + U`)**:
  - Gaza basmıyorken veya gaz pedalı **%20 ve altındayken (alt ölü bölge)** turbo basınç üretmez.
  - **%20 – %100** gaz aralığında hedef boost gaz pedalına orantılı yükselir; tam gazda (`%100`) turbonun maksimum basıncına yakın (`~%97.5 – %98`) kararlı şekilde sabitlenir.
  - Kısmi gazda hızlı dolan / VGT dizel turbolarda geçici dinamik wastegate tavanı uygulanır; tam gazda veya tuş bırakıldığında stok/ECU wastegate ayarı anında geri yüklenir.
- **Dizel Araç Desteği (Alev Yok, Siyah Egzoz Dumanı)**:
  - Dizel motorlar (`requiredEnergyType == "diesel"` veya dizel yakıt deposu) otomatik algılanır.
  - Dizellerde kesinlikle **alev atmaz**; bunun yerine gaz ve boost oranına göre yoğunlaşan siyah dizel egzoz dumanı üretir. Düşük devirli dizel araçlar için otomatik `1000 RPM` tabanlı 2-Step devir kalibrasyonu yapar.
- **3 Sürüş Modu (Gaz Bırakma / Frenleme / Vites Geçişi ALS)**:
  - `STREET (Mild)`: ~%56 hedef boost tutma, yumuşak egzoz patlamaları ve düşük termal yük.
  - `SPORT (Track)`: ~%78 hedef boost tutma, hızlı devreye girme, vites geçişi ALS patlamaları ve orta alev/duman.
  - `RALLY (Full WRC)`: ~%95 hedef boost tutma, sürekli hazır (`always-armed`), seri WRC bang-bang patlamaları, büyük egzoz alevleri (dizelde yoğun duman), gerçekçi egzoz ısınması ve termal koruma molası.
- **2-Step Launch Control (Sabit Kalkış Anti-Lag)**:
  - 2000Hz fizik döngüsünde çalışan kapalı döngülü histerezis kıvılcım kesme (spark-cut) ile hedef devri hassas şekilde tutarken gaz miktarına orantılı boost üretir.
  - Sadece kullanıcının doğrudan bastığı debriyaj (`LShift` / pedal — oyun debriyaj asistanı ile çakışmaz), fren, el freni, boş vites veya `U` tuşu ile çalışır.
  - Kalkış sırasında DCT/Manuel/Sıralı şanzıman debriyajını otomatik ayırıp bırakıldığı anda gecikmesiz fırlatır.
  - **Atmosferik (NA) ve Süperşarjlı Araçlarda 2-Step Desteği**: Turbosu olmayan içten yanmalı araçlarda da **`Shift + U`** (veya dururken **`U` + gaz > %20**) ile ayarlanabilir devirli **2-Step Launch Control**, kıvılcım kesme (spark-cut), egzoz patlamaları ve alev/duman efektleri sorunsuz çalışır.
- **Rolling Anti-Lag (Hareket Halinde Boost Doldurma)**:
  - Giderken **`U` + gaz (> %20)** basılı tutulduğunda mevcut devri kilitler, hızı korurken turboyu gaz miktarına orantılı olarak maksimuma yakın (`~%98`) doldurur; `U` bırakıldığı anda tam basınçla hızlanır.
- **Gerçekçi Ses, Alev/Duman ve Yan Etkiler**:
  - Her aracın kendi motoruna uygun FMOD afterfire ses örneklerini (eksik profillerde yerleşik `i4_01` yedeğini) ve kırılabilir egzoz çıkış düğümlerini (`exhaustEndNodes`) kullanır.
  - BeamNG'nin yerel `triggerAntilag` egzoz ses parametresini, azalan motor frenini, yakıt tüketimini ve egzoz sıcaklığı (`EGT`) artışını doğal olarak besler.
- **Etkileşimli HUD & Radyal Menü**:
  - İsteğe bağlı `Anti-Lag System (ALS)` UI App (boost bar/PSI, gazla hareket eden canlı hedef boost çizgisi, turbo RPM, EGT sıcaklığı, tıklanabilir mod/2-Step butonları).
  - `E` Radyal Menü -> `Vehicle Features` -> `Anti-Lag System`.

## Araç Uyumluluğu
| Araç Tipi | Anti-Lag (`Y` / `Shift + Y`) | 2-Step Launch (`Shift + U` / `U`) | Rolling Anti-Lag (`U`) | Egzoz Efekti |
| --- | :---: | :---: | :---: | :---: |
| **Benzinli Turbo (Stok & Modlu)** | Evet | Evet (Gaza Orantılı Boost + Spark-Cut) | Evet | Patlama + Alev |
| **Dizel Turbo (Stok & Modlu)** | Evet | Evet (Gaza Orantılı Boost + Hardcut) | Evet | Yoğun Siyah Duman (Alevsiz) |
| **Atmosferik (NA) / Süperşarjlı** | Hayır (Turbo yok) | **Evet (2-Step Spark-Cut + Patlama)** | Devir Kilidi (Boost yok) | Benzin: Alev · Dizel: Duman |
| **Elektrikli (EV)** | Hayır | Hayır | Hayır | — |

## Varsayılan Tuşlar (Oyun Genelinde 0 Çakışma)
Tüm tuşlar BeamNG.drive içinde `Options -> Controls -> Vehicle` menüsünden değiştirilebilir:

| Tuş | İşlev |
| --- | --- |
| **`Y`** | Anti-Lag Aç / Kapa (Toggle ON/OFF) |
| **`Shift + Y`** | Mod Değiştir (`STREET` → `SPORT` → `RALLY`) |
| **`U`** *(basılı tut + gaz > %20)* | Rolling Anti-Lag (hareketliyken) / Anlık 2-Step Spool (dururken, gaza orantılı) |
| **`Shift + U`** | 2-Step Launch Control Aç / Kapa (gaz > %20 ile gaza orantılı boost) |
| **`Alt + K`** | 2-Step Launch Devrini Artır (`+250 RPM`) |
| **`Alt + J`** | 2-Step Launch Devrini Azalt (`-250 RPM`) |

## İndirme ve Kurulum
- **Direkt İndir (Son Sürüm):** [universal_antilag_als.zip](https://github.com/alpperen09/beamng-als/releases/latest/download/universal_antilag_als.zip)
- **Tüm Sürümler:** [GitHub Releases](https://github.com/alpperen09/beamng-als/releases/latest)

1. Yukarıdaki bağlantıdan `universal_antilag_als.zip` dosyasını indirin (veya kaynak koddan kendiniz paketleyin).
2. BeamNG Launcher'da **Manage User Folder -> Open User Folder** yolunu açın (varsayılan olarak `%LOCALAPPDATA%\BeamNG.drive\current\`).
3. `universal_antilag_als.zip` dosyasını çıkarmadan şu klasöre kopyalayın:
   ```text
   <BeamNG User Folder>/current/mods/universal_antilag_als.zip
   ```
4. Oyunu açın; **UI Apps -> Edit Apps -> + Add App** menüsünden isteğe bağlı olarak **`Anti-Lag System (ALS)`** göstergesini ekranınıza ekleyebilirsiniz.

## Geliştirme ve Paketleme
`mod/` klasöründe değişiklik yaptıktan sonra yeniden paketlemek ve yerel BeamNG mods klasörünüze otomatik kopyalamak için:
```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\build_mod.ps1
```
Özel bir mods klasörü belirtmek için:
```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\build_mod.ps1 -BeamNGModsDir "<BeamNG User Folder>\current\mods"
```
