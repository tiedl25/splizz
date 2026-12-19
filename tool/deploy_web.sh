#!/bin/sh

rsync -avH build/web/ -e ssh tiedlserver.tiedl.rocks:/var/www/splizz.tiedl.rocks --info=progress2