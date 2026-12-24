# BeamNG.drive Universal Anti-Lag System (ALS)

BeamNG.drive (v0.40+) için oyun dosyalarına dokunmadan çalışan, hem stok hem de modlu **tüm turboşarjlı araçlarda** tam **Anti-Lag (ALS) + 2-Step Launch Control + Rolling Anti-Lag**, **atmosferik (turbosuz) ve süperşarjlı araçlarda ise 2-Step Launch Control** sunan evrensel mod.

## Özellikler
- **Evrensel Turbo Desteği**: Fabrika çıkışı `maxAntilagPower` veya `antiLag` kontrolcüsü olmayan standart ve modlu turbo araçlarda her turbonun kendi `pressurePSI` eğrisini, `wastegate` basıncını, geri-basınç ve sürtünme katsayılarını okuyarak otomatik kalibrasyon yapar.
- **3 Sürüş Modu (Gaz Bırakma / Frenleme / Vites Geçişi ALS)**:
  - `STREET (Mild)`: ~%56 hedef boost tutma, yumuşak egzoz patlamaları ve düşük termal yük.
  - `SPORT (Track)`: ~%78 hedef boost tutma, hızlı devreye girme, vites geçişi ALS patlamaları ve orta alevler.
  - `RALLY (Full WRC)`: ~%95 hedef boost tutma, sürekli hazır (`always-armed`), seri WRC bang-bang patlamaları, büyük egzoz alevleri, gerçekçi egzoz ısınması ve termal koruma molası.
- **2-Step Launch Control (Sabit Kalkış Anti-Lag)**:
  - 2000Hz fizik döngüsünde çalışan kapalı döngülü histerezis kıvılcım kesme (spark-cut) ile hedef devri hassas şekilde tutarken durduğu yerde yüksek boost üretir.
  - Sadece kullanıcının doğrudan bastığı debriyaj (`LShift` / pedal — oyun debriyaj asistanı ile çakışmaz), fren, el freni, boş vites veya `U` tuşu ile çalışır.
  - Kalkış sırasında DCT/Manuel/Sıralı şanzıman debriyajını otomatik ayırıp bırakıldığı anda gecikmesiz fırlatır.
  - **Atmosferik (NA) ve Süperşarjlı Araçlarda 2-Step Desteği**: Turbosu olmayan içten yanmalı araçlarda da **`Shift + U`** (veya dururken **`U`** basılı tutarak) ayarlanabilir devirli **2-Step Launch Control**, kıvılcım kesme (spark-cut), egzoz patlamaları ve alev efektleri sorunsuz çalışır.
- **Rolling Anti-Lag (Hareket Halinde Boost Doldurma)**:
  - Giderken gaz + `U` tuşuna basılı tutulduğunda mevcut devri kilitler, hızı korurken turboyu tam basınca yakın (~%95) doldurur; `U` bırakıldığı anda tam basınçla hızlanır.
- **Gerçekçi Ses, Alev ve Yan Etkiler**:
  - Her aracın kendi motoruna uygun FMOD afterfire ses örneklerini ve kırılabilir egzoz çıkış düğümlerini (`exhaustEndNodes`) kullanır.
  - BeamNG'nin yerel `triggerAntilag` egzoz ses parametresini, BOV kapalı tutma mantığını, azalan motor frenini, yakıt tüketimini ve egzoz sıcaklığı (`EGT`) artışını doğal olarak besler.
- **Etkileşimli HUD & Radyal Menü**:
  - İsteğe bağlı `Anti-Lag System (ALS)` UI App (boost bar/PSI, hedef boost çizgisi, turbo RPM, EGT sıcaklığı, tıklanabilir mod/2-Step butonları).
  - `E` Radyal Menü -> `Vehicle Features` -> `Anti-Lag System`.

## Araç Uyumluluğu
| Araç Tipi | Anti-Lag (`Y` / `Shift + Y`) | 2-Step Launch (`Shift + U` / `U`) | Rolling Anti-Lag (`U`) |
| --- | :---: | :---: | :---: |
| **Turboşarjlı (Stok & Modlu)** | Evet | Evet (Boost + Spark-Cut) | Evet |
| **Atmosferik (NA) / Süperşarjlı** | Hayır (Turbo yok) | **Evet (2-Step Spark-Cut + Patlama/Alev)** | Devir Kilidi + Alev (Boost yok) |
| **Elektrikli (EV)** | Hayır | Hayır | Hayır |

## Varsayılan Tuşlar (Oyun Genelinde 0 Çakışma)
Tüm tuşlar BeamNG.drive içinde `Options -> Controls -> Vehicle` menüsünden değiştirilebilir:

| Tuş | İşlev |
| --- | --- |
| **`Y`** | Anti-Lag Aç / Kapa (Toggle ON/OFF) |
| **`Shift + Y`** | Mod Değiştir (`STREET` → `SPORT` → `RALLY`) |
| **`U`** *(basılı tut)* | Rolling Anti-Lag (hareketliyken) / Anlık 2-Step Spool (dururken) |
| **`Shift + U`** | 2-Step Launch Control Aç / Kapa |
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
