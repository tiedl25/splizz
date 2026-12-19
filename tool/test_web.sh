#!/bin/sh

cd ~/Code/splizz
./tool/build_web.sh
cd build/web
python3 -m http.server 8888
cd ../..