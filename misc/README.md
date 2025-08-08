# Описание как запустить (должно работать +- везде, но делалось на MacOS 15 Sequoia)

## Проверка
Убедитесь, что есть папки images, misc.
В папке misc должны быть логотип и шрифт Inter.ttf.

## Сервер

Устанавливаем Anaconda https://anaconda.org/anaconda/conda

Затем в папке проекта создаем окружение с именем feat_env и версией питона 3.11 (другие версии вызовут конфликты, которые предстоит решать самостоятельно).
```
conda create --name feat_env python=3.11
```

Активируем окружение в папке проекта.
```
conda activate feat_env
```

Устанавливаем зависимости.
```
pip install "py-feat[all]" "opencv-python<4.9" "scipy<1.14" websockets
```

Запускаем сервер.
```
python server-full.py
```

## Клиент

Устанавливаем Love2D https://love2d.org/

Ставим вспомогательные программы на MacOS.
```
brew install imagesnap luajit luarocks openssl@3
```

Ставим cqueues (нужен OpenSSL):
```
OPENSSL_DIR=$(brew --prefix openssl@3) \
luarocks --lua-version=5.1 \
         --lua-dir=$(brew --prefix luajit) \
         install cqueues
```

Ставим lua‑http и dkjson (подтянет всё остальное):
```
luarocks --lua-version=5.1 \
         --lua-dir=$(brew --prefix luajit) \
         install http
```
```
luarocks --lua-version=5.1 \
         --lua-dir=$(brew --prefix luajit) \
         install dkjson
```

Вызываем
1. Убедитесь, что сервер python server-full.py уже запущен
2. Права на камеру даны OpenIDE и Терминалу тут: System Settings -> Privacy & Security -> Camera 

Запускаем Love в текущей директории.
```
/Applications/love.app/Contents/MacOS/love .
```