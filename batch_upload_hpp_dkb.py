#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Batch Uploader Harga HPP Bahan Baku & Resep Menu DKB via /Api (server_db_query)
100% Pure Python Standard Library (tanpa ketergantungan pandas / openpyxl).
Target Endpoint : https://dkb.ebisnis.id/dkb/Api
Otorisasi       : Membaca kunci lokal C:\opt\key.txt (tanpa pernah mencetak isi key)
Sumber Data     : DATA MASTER (1).xlsx (dibaca langsung; dilengkapi katalog tertanam)
"""

import argparse
import csv
import datetime
import json
import os
import re
import sys
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET
import zipfile
from collections import defaultdict

DEFAULT_API_URL = "https://dkb.ebisnis.id/dkb/Api"
DEFAULT_KEY_PATH = r"C:\opt\key.txt"
DEFAULT_EXCEL_NAME = "DATA MASTER (1).xlsx"

EMBEDDED_MASTER_CATALOG_JSON = '{"konversi":{"G-BU01":{"nama":"Beras Premium","satuan_pusat":"Kg","satuan_toko":"Gram","faktor":1000.0},"G-BU02":{"nama":"Tepung Bumbu","satuan_pusat":"Kg","satuan_toko":"Kg","faktor":1.0},"G-BU03":{"nama":"Tepung Breader Mix","satuan_pusat":"Kg","satuan_toko":"Gram","faktor":1000.0},"G-BU04":{"nama":"Tepung Breader Ori Kulit @1 KG","satuan_pusat":"Kg","satuan_toko":"Gram","faktor":1000.0},"G-BU05":{"nama":"Bumbu Marinasi","satuan_pusat":"Kg","satuan_toko":"Kg","faktor":1.0},"G-BU06":{"nama":"Minyak Cair Botol","satuan_pusat":"Liter","satuan_toko":"mL","faktor":1000.0},"G-BU07":{"nama":"Cabe Sachet DKB","satuan_pusat":"Dus","satuan_toko":"Pcs","faktor":500.0},"G-BU08":{"nama":"Tomat Sachet DKB","satuan_pusat":"Dus","satuan_toko":"Pcs","faktor":500.0},"G-BU09":{"nama":"Cabe Sachet Non DKB","satuan_pusat":"Dus","satuan_toko":"Pcs","faktor":1.0},"G-BU10":{"nama":"Tomat Sachet Non DKB","satuan_pusat":"Dus","satuan_toko":"Pcs","faktor":1.0},"G-BU11":{"nama":"Cabe pouch","satuan_pusat":"Pouch","satuan_toko":"Gram","faktor":1000.0},"G-BU12":{"nama":"Tomat pouch","satuan_pusat":"Pouch","satuan_toko":"Gram","faktor":1000.0},"G-BK01":{"nama":"Gula Cair","satuan_pusat":"Kompan","satuan_toko":"mL","faktor":4000.0},"G-BK02":{"nama":"Mayones 1 kg","satuan_pusat":"Kg","satuan_toko":"Gram","faktor":1000.0},"G-BK03":{"nama":"Keju Blok","satuan_pusat":"Pack","satuan_toko":"Porsi","faktor":34.0},"G-BK04":{"nama":"Teh Tong Jie 40 gr","satuan_pusat":"Pack","satuan_toko":"Gram","faktor":40.0},"G-BK05":{"nama":"Keju Slice","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BK06":{"nama":"Black Biscuit Crumb 250 gr","satuan_pusat":"Bks","satuan_toko":"Porsi","faktor":15.0},"G-BK07":{"nama":"Goldenfill Strawbery 250 gr","satuan_pusat":"Bks","satuan_toko":"Gram","faktor":250.0},"G-BK08":{"nama":"Sasa 100 gr","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BK09":{"nama":"Garam","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BK10":{"nama":"Mie Instan","satuan_pusat":"Bks","satuan_toko":"Bks","faktor":1.0},"G-BK11":{"nama":"Saos Hot Porsi","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BK12":{"nama":"Saos Hot 5 gr","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BK13":{"nama":"Saos Hot BBQ Spicy 40 gr","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BK14":{"nama":"Saos Hot BBQ Spicy 50 gr","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BK15":{"nama":"Saos Volcano Lv 2","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BK16":{"nama":"Saos Volcano Lv 3","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BK17":{"nama":"Susu SKM","satuan_pusat":"Kaleng","satuan_toko":"Porsi","faktor":18.0},"G-BK18":{"nama":"Telur","satuan_pusat":"Butir","satuan_toko":"Butir","faktor":1.0},"G-BS01":{"nama":"Cabe Geprek 16 GR","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BS02":{"nama":"Timun 500 gr","satuan_pusat":"Bks","satuan_toko":"Bks","faktor":1.0},"G-BS03":{"nama":"Lettuce Utuh","satuan_pusat":"Gram","satuan_toko":"Gram","faktor":1.0},"G-BS04":{"nama":"New Sambal Matah","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BM01":{"nama":"Lemon Tea Sachet","satuan_pusat":"Sachet","satuan_toko":"Sachet","faktor":1.0},"G-BM02":{"nama":"Orange Sachet","satuan_pusat":"Sachet","satuan_toko":"Sachet","faktor":1.0},"G-BM03":{"nama":"Matcha Latte","satuan_pusat":"Sachet","satuan_toko":"Sachet","faktor":1.0},"G-BM04":{"nama":"Cappucino Sachet","satuan_pusat":"Sachet","satuan_toko":"Sachet","faktor":1.0},"G-BM05":{"nama":"Kopi Caffino","satuan_pusat":"Sachet","satuan_toko":"Sachet","faktor":1.0},"G-BM06":{"nama":"Bubble Strawberry","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BM07":{"nama":"Chocolate","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BM08":{"nama":"Kopi Hitam","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BM09":{"nama":"Perasa Milken Royal Choco","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BM10":{"nama":"Perasa Milken Strawberry","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BM11":{"nama":"Perasa Milken Bubble Gum","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BM12":{"nama":"Perasa Milken Vanilla","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BM13":{"nama":"Soda Strawbery","satuan_pusat":"Botol","satuan_toko":"mL","faktor":200.0},"G-BM14":{"nama":"Teh Pucuk Harum","satuan_pusat":"Botol","satuan_toko":"Botol","faktor":1.0},"G-BM15":{"nama":"Fruity Botol","satuan_pusat":"Botol","satuan_toko":"Botol","faktor":1.0},"G-BM16":{"nama":"Teh Kotak 250 ml","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BM17":{"nama":"Susu Full Cream","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BM18":{"nama":"Susu Coklat","satuan_pusat":"Kotak","satuan_toko":"Kotak","faktor":1.0},"G-BM19":{"nama":"Susu Strawberry","satuan_pusat":"Kotak","satuan_toko":"Kotak","faktor":1.0},"G-BM20":{"nama":"Air Mineral 600 mL","satuan_pusat":"Botol","satuan_toko":"Botol","faktor":1.0},"G-BF01":{"nama":"Roti Bun Reguler","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BF02":{"nama":"Roti Bun Mini","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BF03":{"nama":"Nugget Stik","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BF04":{"nama":"Nugget Burger Reguler","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BF05":{"nama":"Nugget Burger Mini","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BF06":{"nama":"Kentang 90 g","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BF07":{"nama":"Kugawa Original","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BF08":{"nama":"Spagheti Porsi","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BF09":{"nama":"Chicken Steak","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BF10":{"nama":"Chicken Popcorn","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BF11":{"nama":"Sayur Frozen","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BF12":{"nama":"Saus Keju Porsi","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BF13":{"nama":"Cireng Ayam","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BF14":{"nama":"Saos AMP Mix","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BF15":{"nama":"Saos Teriyaki Mix","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BF16":{"nama":"Saos BBQ Mix","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BF17":{"nama":"Saos BBQ RICE BOX","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BF18":{"nama":"Saos Bolognaise Mix","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BF19":{"nama":"Ice Cream 8 Liter","satuan_pusat":"Box","satuan_toko":"Porsi","faktor":70.0},"G-BF20":{"nama":"Mentega 500 gr","satuan_pusat":"Bks","satuan_toko":"Gram","faktor":500.0},"G-BF21":{"nama":"Susu Pasteurisasi","satuan_pusat":"Liter","satuan_toko":"Porsi","faktor":6.0},"G-BF22":{"nama":"Gula Aren 25 gr","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BF23":{"nama":"Kaki Naga","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BF24":{"nama":"Beef Patties","satuan_pusat":"Pack","satuan_toko":"Pcs","faktor":10.0},"G-BF25":{"nama":"Risol Ori","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BF26":{"nama":"Risol Hot","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BF27":{"nama":"Bebek Ungkep 0,9","satuan_pusat":"Bag","satuan_toko":"Pcs","faktor":4.0},"G-BF28":{"nama":"Bumbu Hitam","satuan_pusat":"Porsi","satuan_toko":"Porsi","faktor":1.0},"G-BP01":{"nama":"Paperbag Ayam DR","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP02":{"nama":"Paperbag Ayam AB","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP03":{"nama":"Paperbag Ayam Gepsu","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP04":{"nama":"Paperbag Ayam HAS","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP05":{"nama":"Paperbag Kentang DR","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP06":{"nama":"Paperbag Kentang AB","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP07":{"nama":"Paperbag Kentang Gepsu","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP08":{"nama":"Paperbag Kentang HAS","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP09":{"nama":"Box All In One DR","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP10":{"nama":"Box All In One AB","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP11":{"nama":"Box All In One Gepsu","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP12":{"nama":"Box All In One HAS","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP13":{"nama":"Box Snack DR","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP14":{"nama":"Box Snack AB","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP15":{"nama":"Box Snack Gepsu","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP16":{"nama":"Box Snack HAS","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP17":{"nama":"Kertas Nasi DR","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP18":{"nama":"Kertas Nasi AB","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP19":{"nama":"Kertas Nasi Gepsu","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP20":{"nama":"Kertas Nasi HAS","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP21":{"nama":"Kertas Nasi Polos","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP22":{"nama":"Kertas Burger","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP23":{"nama":"Tray Nasi DR","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP24":{"nama":"Tray Nasi AB","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP25":{"nama":"Tray Nasi Gepsu","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP26":{"nama":"Tray Nasi Has","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP27":{"nama":"Tray Snack DR","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP28":{"nama":"Tray Snack AB","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP29":{"nama":"Tray Snack Gepsu","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP30":{"nama":"Tray Snack Has","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP31":{"nama":"Rice Box DR","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP32":{"nama":"Rice Box Ab","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP33":{"nama":"Rice Box Gepsu","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP34":{"nama":"Rice Box Has","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP35":{"nama":"Box Family AB","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP36":{"nama":"Box Family Delicious","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP37":{"nama":"Box Telur Dadar Geprek","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP38":{"nama":"Gelas 16 DR","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP39":{"nama":"Gelas 16 AB","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP40":{"nama":"Gelas 16 Gepsu","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP41":{"nama":"Gelas 16 HAS","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP42":{"nama":"Gelas 12 DR","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP43":{"nama":"Gelas 12 AB","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP44":{"nama":"Gelas 12 Gepsu","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP45":{"nama":"Gelas 12 HAS","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP46":{"nama":"Plastik Kecil DR @100","satuan_pusat":"Pack","satuan_toko":"Pcs","faktor":100.0},"G-BP47":{"nama":"Plastik Tanggung DR @100","satuan_pusat":"Pack","satuan_toko":"Pcs","faktor":100.0},"G-BP48":{"nama":"Tutup Cembung Tebal","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP49":{"nama":"Tutup Datar Oval","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP50":{"nama":"Sendok Steril @100","satuan_pusat":"Pack","satuan_toko":"Pcs","faktor":100.0},"G-BP51":{"nama":"Garpu Steril @100","satuan_pusat":"Pack","satuan_toko":"Pcs","faktor":100.0},"G-BP52":{"nama":"Plastik Kecil @100","satuan_pusat":"Pack","satuan_toko":"Pcs","faktor":100.0},"G-BP53":{"nama":"Plastik Tanggung @100","satuan_pusat":"Pack","satuan_toko":"Pcs","faktor":100.0},"G-BP54":{"nama":"Plastik Kecil","satuan_pusat":"Pack","satuan_toko":"Pcs","faktor":50.0},"G-BP55":{"nama":"Plastik Tanggung","satuan_pusat":"Pack","satuan_toko":"Pcs","faktor":30.0},"G-BP56":{"nama":"Plastik Besar Putih","satuan_pusat":"Pack","satuan_toko":"Pcs","faktor":14.0},"G-BP57":{"nama":"Plastik T","satuan_pusat":"Pack","satuan_toko":"Pcs","faktor":100.0},"G-BP58":{"nama":"Sedotan Steril @250","satuan_pusat":"Pack","satuan_toko":"Pcs","faktor":250.0},"G-BP59":{"nama":"Tissu Makan","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP60":{"nama":"Tissu Gulung","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP61":{"nama":"Nota Pesanan dr","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP62":{"nama":"Nota Pesanan ab","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP63":{"nama":"Nota Pesanan gepsu","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP64":{"nama":"Nota Pesanan has","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP65":{"nama":"Plastik Sampah","satuan_pusat":"Pack","satuan_toko":"Pcs","faktor":1.0},"G-BP66":{"nama":"Plastik 14x35","satuan_pusat":"Pack","satuan_toko":"Pcs","faktor":100.0},"G-BP67":{"nama":"Plastik Klip 10x15","satuan_pusat":"Pack","satuan_toko":"Pcs","faktor":100.0},"G-BP68":{"nama":"Cup Saos Keju","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP69":{"nama":"Alas box","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP70":{"nama":"Karet","satuan_pusat":"Pack","satuan_toko":"Pack","faktor":1.0},"G-BP71":{"nama":"Kertas Kasir","satuan_pusat":"Roll","satuan_toko":"Roll","faktor":1.0},"G-BP72":{"nama":"Sendok Ice Cream Steril","satuan_pusat":"Pack","satuan_toko":"Pcs","faktor":50.0},"G-BP73":{"nama":"Thinwall Ice Cream","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP74":{"nama":"Cup Sealer @750 pcs","satuan_pusat":"Roll","satuan_toko":"Roll","faktor":1.0},"G-BP75":{"nama":"Cup Sealer @500 pcs","satuan_pusat":"Roll","satuan_toko":"Roll","faktor":1.0},"G-BP76":{"nama":"Paper Bowl","satuan_pusat":"pcs","satuan_toko":"pcs","faktor":1.0},"G-BP77":{"nama":"Paper cup +Tutup+Sedotan","satuan_pusat":"pcs","satuan_toko":"pcs","faktor":1.0},"G-BP78":{"nama":"Cup Sambal 35ml","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BP79":{"nama":"Paper Cup Kulit 6,5 oz","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BSN01":{"nama":"Pembersih Tangan","satuan_pusat":"Liter","satuan_toko":"Liter","faktor":1.0},"G-BSN02":{"nama":"Pembersih Piring","satuan_pusat":"Pouch","satuan_toko":"Pouch","faktor":1.0},"G-BSN03":{"nama":"Pembersih Lantai","satuan_pusat":"Liter","satuan_toko":"Liter","faktor":1.0},"G-BSN04":{"nama":"Pembersih Kaca","satuan_pusat":"Pouch","satuan_toko":"Pouch","faktor":1.0},"G-BSN05":{"nama":"Spons Kawat","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BSN06":{"nama":"Sabun Colek","satuan_pusat":"Bks","satuan_toko":"Bks","faktor":1.0},"G-BI01":{"nama":"Mug","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BI02":{"nama":"Seragam Laki2","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BI03":{"nama":"Seragam Perempuan","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0},"G-BI04":{"nama":"Lampu Warmer","satuan_pusat":"Pcs","satuan_toko":"Pcs","faktor":1.0}},"packing_master":{"P-BU01":{"nama":"Tepung LM","satuan":"Ball"},"P-BU02":{"nama":"Tepung Tulip","satuan":"Ball"},"P-BU03":{"nama":"Tepung Bumbu Premix \\"ASP\\"","satuan":"Kg"},"P-BU04":{"nama":"Tepung Premix","satuan":"Kg"},"P-BU05":{"nama":"Tepung Premix Tulip","satuan":"Kg"},"P-BU06":{"nama":"Gula","satuan":"Ball"},"P-BU07":{"nama":"Gula Kiloan","satuan":"Kg"},"P-BK01":{"nama":"OREO Pack","satuan":"Pack"},"P-BK02":{"nama":"Golden Fill Strawbery","satuan":"Pack"},"P-BK03":{"nama":"Golden Fill Strawbery Porsi","satuan":"Bks"},"P-BK04":{"nama":"Saos Hot BBQ","satuan":"Pack"},"P-BK05":{"nama":"Saos Hot BBQ 40 gr","satuan":"Porsi"},"P-BK06":{"nama":"Saos Hot BBQ 50 gr","satuan":"Porsi"},"P-BK07":{"nama":"Saus Volcano lvl 2","satuan":"Pack"},"P-BK08":{"nama":"Saus Volcano lvl 2","satuan":"Porsi"},"P-BK09":{"nama":"Saus Volcano lvl 3","satuan":"Pack"},"P-BK10":{"nama":"Saus Volcano lvl 3","satuan":"Porsi"},"P-BM01":{"nama":"Kopi Hitam","satuan":"Porsi"},"P-BM02":{"nama":"Bubble Time Strawberry","satuan":"Pack"},"P-BM03":{"nama":"Bubble Time Strawberry","satuan":"Porsi"},"P-BM04":{"nama":"Royal Choco","satuan":"Pack"},"P-BM05":{"nama":"Royal Choco","satuan":"Porsi"},"P-BS01":{"nama":"Bawang Merah","satuan":"Gram"},"P-BS02":{"nama":"Bawang Putih","satuan":"Gram"},"P-BS03":{"nama":"Daun Jeruk","satuan":"Gram"},"P-BS04":{"nama":"Sereh","satuan":"Gram"},"P-BS05":{"nama":"Bombay","satuan":"Gram"},"P-BS06":{"nama":"Cabe Geprek / Matah Segar","satuan":"Gram"},"P-BS07":{"nama":"Geprek 16 gr","satuan":"Porsi"},"P-BS08":{"nama":"Geprek NEW 16 gr","satuan":"Porsi"},"P-BS09":{"nama":"Sambal Matah","satuan":"Porsi"},"P-BF01":{"nama":"Gula Aren Literan","satuan":"Botol"},"P-BF02":{"nama":"Gula Aren Porsi 25 gr","satuan":"Porsi"},"P-BF03":{"nama":"Kentang Dus","satuan":"Dus"},"P-BF04":{"nama":"Kentang ( 2.5 kg )","satuan":"Pack"},"P-BF05":{"nama":"Kentang (2 kg)","satuan":"Pack"},"P-BF06":{"nama":"Kentang 90 gr","satuan":"Porsi"},"P-BF07":{"nama":"Lafonte Spagheti Sedani","satuan":"Pack"},"P-BF08":{"nama":"Lafonte Spagheti Sedani NEW","satuan":"Porsi"},"P-BF09":{"nama":"Saus Bolognaise","satuan":"Pack"},"P-BF10":{"nama":"Saus Bolognaise Mix","satuan":"Porsi"},"P-BF11":{"nama":"Sayur Frozen","satuan":"Pack"},"P-BF12":{"nama":"Sayur Frozen","satuan":"Porsi"},"P-BF13":{"nama":"Saus Keju","satuan":"Pack"},"P-BF14":{"nama":"Saus Keju Porsi","satuan":"Porsi"},"P-BF15":{"nama":"Saos AMP Mix","satuan":"Porsi"},"P-BF16":{"nama":"Saus Teriyaki Saori","satuan":"Botol"},"P-BF17":{"nama":"Saus Teriyaki Saori Porsi","satuan":"Porsi"},"P-BF18":{"nama":"Saus BBQ DELMONTE","satuan":"Pack"},"P-BF19":{"nama":"Saos BBQ Mix","satuan":"Porsi"},"P-BF20":{"nama":"Saus BBQ Rice Box","satuan":"Porsi"},"P-BF21":{"nama":"Gula","satuan":"Kg"},"P-BF22":{"nama":"Maezena","satuan":"Kg"},"P-BF23":{"nama":"Cabe Kompan","satuan":"Derigen"},"P-BF24":{"nama":"Tomat Kompan","satuan":"Derigen"},"P-BPG01":{"nama":"PE 7X20","satuan":"Pack"},"P-BPG02":{"nama":"PE 10X20","satuan":"Pack"},"P-BPG03":{"nama":"PE 14X35","satuan":"Pack"},"P-BPG04":{"nama":"PE 20X40","satuan":"Pack"},"P-BPG05":{"nama":"PP 7x 12 (0,6)","satuan":"Pack"}},"gudang_sup":[{"kode_sup":"G-BU01A","nama":"Beras Premium","satuan":"Kg","harga_beli":16500.0,"harga_jual":18400.0},{"kode_sup":"G-BU01B","nama":"Beras Premium","satuan":"Kg","harga_beli":15800.0,"harga_jual":18400.0},{"kode_sup":"G-BU01C","nama":"Beras Premium","satuan":"kg","harga_beli":15800.0,"harga_jual":18400.0},{"kode_sup":"G-BU02A","nama":"Tepung Bumbu","satuan":"Kg","harga_beli":75500.0,"harga_jual":86825.0},{"kode_sup":"G-BU02B","nama":"Tepung Bumbu","satuan":"Kg","harga_beli":32000.0,"harga_jual":64000.0},{"kode_sup":"G-BU03P","nama":"Tepung Breader Mix","satuan":"Kg","harga_beli":13866.0,"harga_jual":20799.0},{"kode_sup":"G-BU04A","nama":"Tepung Breader Ori Kulit @1 KG","satuan":"Kg","harga_beli":17500.0,"harga_jual":21701.0},{"kode_sup":"G-BU05A","nama":"Bumbu Marinasi","satuan":"Kg","harga_beli":94000.0,"harga_jual":105800.0},{"kode_sup":"G-BU05B","nama":"Bumbu Marinasi","satuan":"Kg","harga_beli":41000.0,"harga_jual":82000.0},{"kode_sup":"G-BU06A","nama":"Minyak Cair Botol","satuan":"Liter","harga_beli":20983.33333,"harga_jual":24916.0},{"kode_sup":"G-BU06B","nama":"Minyak Cair Botol","satuan":"Liter","harga_beli":20983.366009,"harga_jual":24916.0},{"kode_sup":"G-BU07A","nama":"Cabe Sachet DKB","satuan":"Dus","harga_beli":125000.0,"harga_jual":143750.0},{"kode_sup":"G-BU07B","nama":"Cabe Sachet DKB","satuan":"Dus","harga_beli":125000.0,"harga_jual":143750.0},{"kode_sup":"G-BU08A","nama":"Tomat Sachet DKB","satuan":"Dus","harga_beli":110000.0,"harga_jual":126500.0},{"kode_sup":"G-BU09A","nama":"Cabe Sachet Non DKB","satuan":"Dus","harga_beli":117500.0,"harga_jual":140970.0},{"kode_sup":"G-BU10A","nama":"Tomat Sachet Non DKB","satuan":"Dus","harga_beli":100800.0,"harga_jual":125658.0},{"kode_sup":"G-BU11A","nama":"Cabe pouch","satuan":"Pouch","harga_beli":19160.0,"harga_jual":22310.0},{"kode_sup":"G-BU11B","nama":"Cabe pouch","satuan":"Pouch","harga_beli":12200.0,"harga_jual":22310.0},{"kode_sup":"G-BU11C","nama":"Cabe pouch","satuan":"Pouch","harga_beli":11100.0,"harga_jual":22310.0},{"kode_sup":"G-BU12A","nama":"Tomat pouch","satuan":"Pouch","harga_beli":14900.0,"harga_jual":17135.0},{"kode_sup":"G-BU12B","nama":"Tomat pouch","satuan":"Pouch","harga_beli":11800.0,"harga_jual":17135.0},{"kode_sup":"G-BK01A","nama":"Gula Cair","satuan":"Kompan","harga_beli":60610.0,"harga_jual":74750.0},{"kode_sup":"G-BK01B","nama":"Gula Cair","satuan":"Kompan","harga_beli":57420.0,"harga_jual":74750.0},{"kode_sup":"G-BK01C","nama":"Gula Cair","satuan":"Kompan","harga_beli":65000.0,"harga_jual":74750.0},{"kode_sup":"G-BK02A","nama":"Mayones 1 kg","satuan":"Kg","harga_beli":27400.0,"harga_jual":32200.0},{"kode_sup":"G-BK03A","nama":"Keju Blok","satuan":"Pack","harga_beli":11822.0,"harga_jual":15318.0},{"kode_sup":"G-BK03B","nama":"Keju Blok","satuan":"Pack","harga_beli":11008.0,"harga_jual":15318.0},{"kode_sup":"G-BK04A","nama":"Teh Tong Jie 40 gr","satuan":"Pack","harga_beli":3450.0,"harga_jual":3968.0},{"kode_sup":"G-BK05A","nama":"Keju Slice","satuan":"Pcs","harga_beli":1300.0,"harga_jual":2108.0},{"kode_sup":"G-BK05B","nama":"Keju Slice","satuan":"Pcs","harga_beli":1245.0,"harga_jual":2108.0},{"kode_sup":"G-BK06P","nama":"Black Biscuit Crumb 250 gr","satuan":"Bks","harga_beli":13250.0,"harga_jual":15372.0},{"kode_sup":"G-BK07P","nama":"Goldenfill Strawbery 250 gr","satuan":"Bks","harga_beli":12500.0,"harga_jual":14375.0},{"kode_sup":"G-BK08A","nama":"Sasa 100 gr","satuan":"Pcs","harga_beli":5500.0,"harga_jual":6325.0},{"kode_sup":"G-BK08B","nama":"Sasa 100 gr","satuan":"Pcs","harga_beli":5271.0,"harga_jual":6325.0},{"kode_sup":"G-BK09A","nama":"Garam","satuan":"Pcs","harga_beli":1300.0,"harga_jual":1725.0},{"kode_sup":"G-BK10A","nama":"Mie Instan","satuan":"Bks","harga_beli":2762.0,"harga_jual":3570.0},{"kode_sup":"G-BK10B","nama":"Mie Instan","satuan":"Bks","harga_beli":3250.0,"harga_jual":3570.0},{"kode_sup":"G-BK11P","nama":"Saos Hot Porsi","satuan":"Porsi","harga_beli":1969.0,"harga_jual":2690.0},{"kode_sup":"G-BK12P","nama":"Saos Hot 5 gr","satuan":"Porsi","harga_beli":204.0,"harga_jual":227.0},{"kode_sup":"G-BK13P","nama":"Saos Hot BBQ Spicy 40 gr","satuan":"Porsi","harga_beli":1560.0,"harga_jual":1892.0},{"kode_sup":"G-BK14P","nama":"Saos Hot BBQ Spicy 50 gr","satuan":"Porsi","harga_beli":1920.0,"harga_jual":2324.0},{"kode_sup":"G-BK15P","nama":"Saos Volcano Lv 2","satuan":"Porsi","harga_beli":1650.0,"harga_jual":1900.0},{"kode_sup":"G-BK16P","nama":"Saos Volcano Lv 3","satuan":"Porsi","harga_beli":1650.0,"harga_jual":1900.0},{"kode_sup":"G-BK17A","nama":"Susu SKM","satuan":"Kaleng","harga_beli":12604.0,"harga_jual":14030.0},{"kode_sup":"G-BK17B","nama":"Susu SKM","satuan":"Kaleng","harga_beli":13021.0,"harga_jual":14030.0},{"kode_sup":"G-BK17C","nama":"Susu SKM","satuan":"Kaleng","harga_beli":13021.0,"harga_jual":14975.0},{"kode_sup":"G-BK17D","nama":"Susu SKM","satuan":"Kaleng","harga_beli":13334.0,"harga_jual":14030.0},{"kode_sup":"G-BK18A","nama":"Telur","satuan":"Butir","harga_beli":2000.0,"harga_jual":2300.0},{"kode_sup":"G-BS01P","nama":"Cabe Geprek 16 GR","satuan":"Porsi","harga_beli":1903.0,"harga_jual":2208.0},{"kode_sup":"G-BS02A","nama":"Timun 500 gr","satuan":"Bks","harga_beli":9000.0,"harga_jual":14950.0},{"kode_sup":"G-BS02B","nama":"Timun 500 gr","satuan":"Bks","harga_beli":9000.0,"harga_jual":14950.0},{"kode_sup":"G-BS03A","nama":"Lettuce Utuh","satuan":"Gram","harga_beli":31.0,"harga_jual":61.0},{"kode_sup":"G-BS04P","nama":"New Sambal Matah","satuan":"Porsi","harga_beli":2263.0,"harga_jual":3077.0},{"kode_sup":"G-BM01A","nama":"Lemon Tea Sachet","satuan":"Sachet","harga_beli":1417.0,"harga_jual":1725.0},{"kode_sup":"G-BM02A","nama":"Orange Sachet","satuan":"Sachet","harga_beli":1326.0,"harga_jual":1737.0},{"kode_sup":"G-BM03A","nama":"Matcha Latte","satuan":"Sachet","harga_beli":1950.0,"harga_jual":2300.0},{"kode_sup":"G-BM04A","nama":"Cappucino Sachet","satuan":"Sachet","harga_beli":2069.0,"harga_jual":2415.0},{"kode_sup":"G-BM05A","nama":"Kopi Caffino","satuan":"Sachet","harga_beli":2534.0,"harga_jual":3105.0},{"kode_sup":"G-BM06P","nama":"Bubble Strawberry","satuan":"Porsi","harga_beli":1940.0,"harga_jual":2231.0},{"kode_sup":"G-BM07P","nama":"Chocolate","satuan":"Porsi","harga_beli":1083.0,"harga_jual":1717.0},{"kode_sup":"G-BM08P","nama":"Kopi Hitam","satuan":"Porsi","harga_beli":1200.0,"harga_jual":1494.0},{"kode_sup":"G-BM09A","nama":"Perasa Milken Royal Choco","satuan":"Porsi","harga_beli":1800.0,"harga_jual":2875.0},{"kode_sup":"G-BM10A","nama":"Perasa Milken Strawberry","satuan":"Porsi","harga_beli":1800.0,"harga_jual":2875.0},{"kode_sup":"G-BM11A","nama":"Perasa Milken Bubble Gum","satuan":"Porsi","harga_beli":1800.0,"harga_jual":2875.0},{"kode_sup":"G-BM12A","nama":"Perasa Milken Vanilla","satuan":"Porsi","harga_beli":1800.0,"harga_jual":2875.0},{"kode_sup":"G-BM13A","nama":"Soda Strawbery","satuan":"Botol","harga_beli":2209.0,"harga_jual":2760.0},{"kode_sup":"G-BM14A","nama":"Teh Pucuk Harum","satuan":"Botol","harga_beli":2584.0,"harga_jual":2887.0},{"kode_sup":"G-BM14B","nama":"Teh Pucuk Harum","satuan":"Botol","harga_beli":2510.0,"harga_jual":2887.0},{"kode_sup":"G-BM15A","nama":"Fruity Botol","satuan":"Botol","harga_beli":5667.0,"harga_jual":6300.0},{"kode_sup":"G-BM16A","nama":"Teh Kotak 250 ml","satuan":"Pcs","harga_beli":2855.0,"harga_jual":3284.0},{"kode_sup":"G-BM17A","nama":"Susu Full Cream","satuan":"Pcs","harga_beli":2913.0,"harga_jual":3220.0},{"kode_sup":"G-BM18A","nama":"Susu Coklat","satuan":"Kotak","harga_beli":2913.0,"harga_jual":3220.0},{"kode_sup":"G-BM19A","nama":"Susu Strawberry","satuan":"Kotak","harga_beli":2913.0,"harga_jual":3220.0},{"kode_sup":"G-BM20A","nama":"Air Mineral 600 mL","satuan":"Botol","harga_beli":1570.0,"harga_jual":1806.0},{"kode_sup":"G-BF01A","nama":"Roti Bun Reguler","satuan":"Pcs","harga_beli":2700.0,"harga_jual":3105.0},{"kode_sup":"G-BF01B","nama":"Roti Bun Reguler","satuan":"Pcs","harga_beli":2275.0,"harga_jual":2875.0},{"kode_sup":"G-BF02A","nama":"Roti Bun Mini","satuan":"Pcs","harga_beli":1400.0,"harga_jual":1639.0},{"kode_sup":"G-BF02B","nama":"Roti Bun Mini","satuan":"Pcs","harga_beli":1425.0,"harga_jual":1639.0},{"kode_sup":"G-BF03A","nama":"Nugget Stik","satuan":"Porsi","harga_beli":4700.0,"harga_jual":5405.0},{"kode_sup":"G-BF04A","nama":"Nugget Burger Reguler","satuan":"Porsi","harga_beli":4300.0,"harga_jual":4945.0},{"kode_sup":"G-BF05A","nama":"Nugget Burger Mini","satuan":"Porsi","harga_beli":2600.0,"harga_jual":2990.0},{"kode_sup":"G-BF06P","nama":"Kentang 90 g","satuan":"Porsi","harga_beli":3150.0,"harga_jual":3818.0},{"kode_sup":"G-BF07A","nama":"Kugawa Original","satuan":"Porsi","harga_beli":5300.0,"harga_jual":6095.0},{"kode_sup":"G-BF08P","nama":"Spagheti Porsi","satuan":"Porsi","harga_beli":2215.0,"harga_jual":2768.0},{"kode_sup":"G-BF09A","nama":"Chicken Steak","satuan":"Porsi","harga_beli":5900.0,"harga_jual":6785.0},{"kode_sup":"G-BF10A","nama":"Chicken Popcorn","satuan":"Porsi","harga_beli":3800.0,"harga_jual":3800.0},{"kode_sup":"G-BF11P","nama":"Sayur Frozen","satuan":"Porsi","harga_beli":884.0,"harga_jual":1094.0},{"kode_sup":"G-BF12P","nama":"Saus Keju Porsi","satuan":"Porsi","harga_beli":2331.0,"harga_jual":2681.0},{"kode_sup":"G-BF13A","nama":"Cireng Ayam","satuan":"Pcs","harga_beli":1950.0,"harga_jual":2185.0},{"kode_sup":"G-BF14P","nama":"Saos AMP Mix","satuan":"Porsi","harga_beli":3458.0,"harga_jual":3976.0},{"kode_sup":"G-BF15P","nama":"Saos Teriyaki Mix","satuan":"Porsi","harga_beli":2242.0,"harga_jual":4092.0},{"kode_sup":"G-BF16P","nama":"Saos BBQ Mix","satuan":"Porsi","harga_beli":3984.0,"harga_jual":4582.0},{"kode_sup":"G-BF17P","nama":"Saos BBQ Rice Box","satuan":"Porsi","harga_beli":1992.0,"harga_jual":2291.0},{"kode_sup":"G-BF18P","nama":"Saos Bolognaise Mix","satuan":"Porsi","harga_beli":2437.0,"harga_jual":2875.0},{"kode_sup":"G-BF19A","nama":"Ice Cream 8 Liter","satuan":"Box","harga_beli":140000.0,"harga_jual":167000.0},{"kode_sup":"G-BF20A","nama":"Mentega 500 gr","satuan":"Bks","harga_beli":11500.0,"harga_jual":13225.0},{"kode_sup":"G-BF21A","nama":"Susu Pasteurisasi","satuan":"Liter","harga_beli":12000.0,"harga_jual":12000.0},{"kode_sup":"G-BF22P","nama":"Gula Aren 25 gr","satuan":"Porsi","harga_beli":1250.0,"harga_jual":1438.0},{"kode_sup":"G-BF23A","nama":"Kaki Naga","satuan":"Porsi","harga_beli":4700.0,"harga_jual":5405.0},{"kode_sup":"G-BF24A","nama":"Beef Patties","satuan":"Pack","harga_beli":35502.0,"harga_jual":46000.0},{"kode_sup":"G-BF25A","nama":"Risol Ori","satuan":"Pcs","harga_beli":1400.0,"harga_jual":1400.0},{"kode_sup":"G-BF26A","nama":"Risol Hot","satuan":"Pcs","harga_beli":1700.0,"harga_jual":1700.0},{"kode_sup":"G-BF27A","nama":"Bebek Ungkep 0,9","satuan":"Bag","harga_beli":59660.0,"harga_jual":62643.0},{"kode_sup":"G-BF28A","nama":"Bumbu Hitam","satuan":"Porsi","harga_beli":3672.0,"harga_jual":4223.0},{"kode_sup":"G-BP01A","nama":"Paperbag Ayam DR","satuan":"Pcs","harga_beli":207.0,"harga_jual":240.0},{"kode_sup":"G-BP01B","nama":"Paperbag Ayam DR","satuan":"Pcs","harga_beli":200.0,"harga_jual":240.0},{"kode_sup":"G-BP01B","nama":"Paperbag Ayam DR","satuan":"Pcs","harga_beli":192.0,"harga_jual":240.0},{"kode_sup":"G-BP02A","nama":"Paperbag Ayam AB","satuan":"Pcs","harga_beli":200.0,"harga_jual":240.0},{"kode_sup":"G-BP03A","nama":"Paperbag Ayam Gepsu","satuan":"Pcs","harga_beli":200.0,"harga_jual":385.0},{"kode_sup":"G-BP04A","nama":"Paperbag Ayam HAS","satuan":"Pcs","harga_beli":200.0,"harga_jual":287.0},{"kode_sup":"G-BP05A","nama":"Paperbag Kentang DR","satuan":"Pcs","harga_beli":118.0,"harga_jual":207.0},{"kode_sup":"G-BP06A","nama":"Paperbag Kentang AB","satuan":"Pcs","harga_beli":118.0,"harga_jual":136.0},{"kode_sup":"G-BP07A","nama":"Paperbag Kentang Gepsu","satuan":"Pcs","harga_beli":160.0,"harga_jual":221.0},{"kode_sup":"G-BP08A","nama":"Paperbag Kentang HAS","satuan":"Pcs","harga_beli":160.0,"harga_jual":221.0},{"kode_sup":"G-BP09A","nama":"Box All In One DR","satuan":"Pcs","harga_beli":715.0,"harga_jual":840.0},{"kode_sup":"G-BP09B","nama":"Box All In One DR","satuan":"Pcs","harga_beli":695.0,"harga_jual":840.0},{"kode_sup":"G-BP09C","nama":"Box All In One DR","satuan":"Pcs","harga_beli":730.0,"harga_jual":840.0},{"kode_sup":"G-BP10A","nama":"Box All In One AB","satuan":"Pcs","harga_beli":715.0,"harga_jual":966.0},{"kode_sup":"G-BP10B","nama":"Box All In One AB","satuan":"Pcs","harga_beli":735.0,"harga_jual":966.0},{"kode_sup":"G-BP11A","nama":"Box All In One Gepsu","satuan":"Pcs","harga_beli":795.0,"harga_jual":920.0},{"kode_sup":"G-BP12A","nama":"Box All In One HAS","satuan":"Pcs","harga_beli":700.0,"harga_jual":966.0},{"kode_sup":"G-BP13A","nama":"Box Snack DR","satuan":"Pcs","harga_beli":565.0,"harga_jual":650.0},{"kode_sup":"G-BP14A","nama":"Box Snack AB","satuan":"Pcs","harga_beli":565.0,"harga_jual":650.0},{"kode_sup":"G-BP15A","nama":"Box Snack Gepsu","satuan":"Pcs","harga_beli":565.0,"harga_jual":700.0},{"kode_sup":"G-BP16A","nama":"Box Snack HAS","satuan":"Pcs","harga_beli":600.0,"harga_jual":700.0},{"kode_sup":"G-BP17A","nama":"Kertas Nasi DR","satuan":"Pcs","harga_beli":143.0,"harga_jual":165.0},{"kode_sup":"G-BP18A","nama":"Kertas Nasi AB","satuan":"Pcs","harga_beli":105.0,"harga_jual":129.0},{"kode_sup":"G-BP19A","nama":"Kertas Nasi Gepsu","satuan":"Pcs","harga_beli":250.0,"harga_jual":276.0},{"kode_sup":"G-BP20A","nama":"Kertas Nasi HAS","satuan":"Pcs","harga_beli":175.0,"harga_jual":213.0},{"kode_sup":"G-BP21A","nama":"Kertas Nasi Polos","satuan":"Pcs","harga_beli":85.0,"harga_jual":133.0},{"kode_sup":"G-BP22A","nama":"Kertas Burger","satuan":"Pcs","harga_beli":340.0,"harga_jual":391.0},{"kode_sup":"G-BP23A","nama":"Tray Nasi DR","satuan":"Pcs","harga_beli":360.0,"harga_jual":500.0},{"kode_sup":"G-BP24A","nama":"Tray Nasi AB","satuan":"Pcs","harga_beli":360.0,"harga_jual":500.0},{"kode_sup":"G-BP25A","nama":"Tray Nasi Gepsu","satuan":"Pcs","harga_beli":360.0,"harga_jual":500.0},{"kode_sup":"G-BP26A","nama":"Tray Nasi Has","satuan":"Pcs","harga_beli":360.0,"harga_jual":500.0},{"kode_sup":"G-BP27A","nama":"Tray Snack DR","satuan":"Pcs","harga_beli":260.0,"harga_jual":465.0},{"kode_sup":"G-BP28A","nama":"Tray Snack AB","satuan":"Pcs","harga_beli":260.0,"harga_jual":465.0},{"kode_sup":"G-BP29A","nama":"Tray Snack Gepsu","satuan":"Pcs","harga_beli":260.0,"harga_jual":465.0},{"kode_sup":"G-BP30A","nama":"Tray Snack Has","satuan":"Pcs","harga_beli":260.0,"harga_jual":465.0},{"kode_sup":"G-BP31A","nama":"Rice Box DR","satuan":"Pcs","harga_beli":750.0,"harga_jual":863.0},{"kode_sup":"G-BP32A","nama":"Rice Box Ab","satuan":"Pcs","harga_beli":750.0,"harga_jual":863.0},{"kode_sup":"G-BP33A","nama":"Rice Box Gepsu","satuan":"Pcs","harga_beli":750.0,"harga_jual":863.0},{"kode_sup":"G-BP34A","nama":"Rice Box Has","satuan":"Pcs","harga_beli":750.0,"harga_jual":863.0},{"kode_sup":"G-BP35A","nama":"Box Family AB","satuan":"Pcs","harga_beli":1750.0,"harga_jual":2013.0},{"kode_sup":"G-BP36A","nama":"Box Family Delicious","satuan":"Pcs","harga_beli":1750.0,"harga_jual":2013.0},{"kode_sup":"G-BP37A","nama":"Box Telur Dadar Geprek","satuan":"Pcs","harga_beli":740.0,"harga_jual":851.0},{"kode_sup":"G-BP38A","nama":"Gelas 16 DR","satuan":"Pcs","harga_beli":500.0,"harga_jual":683.0},{"kode_sup":"G-BP38B","nama":"Gelas 16 DR","satuan":"Pcs","harga_beli":555.0,"harga_jual":683.0},{"kode_sup":"G-BP39A","nama":"Gelas 16 AB","satuan":"Pcs","harga_beli":500.0,"harga_jual":683.0},{"kode_sup":"G-BP39B","nama":"Gelas 16 AB","satuan":"Pcs","harga_beli":555.0,"harga_jual":683.0},{"kode_sup":"G-BP40A","nama":"Gelas 16 Gepsu","satuan":"Pcs","harga_beli":500.0,"harga_jual":683.0},{"kode_sup":"G-BP41A","nama":"Gelas 16 HAS","satuan":"Pcs","harga_beli":500.0,"harga_jual":683.0},{"kode_sup":"G-BP42A","nama":"Gelas 12 DR","satuan":"Pcs","harga_beli":500.0,"harga_jual":575.0},{"kode_sup":"G-BP43A","nama":"Gelas 12 AB","satuan":"Pcs","harga_beli":500.0,"harga_jual":575.0},{"kode_sup":"G-BP44A","nama":"Gelas 12 Gepsu","satuan":"Pcs","harga_beli":500.0,"harga_jual":575.0},{"kode_sup":"G-BP45A","nama":"Gelas 12 HAS","satuan":"Pcs","harga_beli":500.0,"harga_jual":575.0},{"kode_sup":"G-BP46A","nama":"Plastik Kecil DR @100","satuan":"Pack","harga_beli":18000.0,"harga_jual":20700.0},{"kode_sup":"G-BP47A","nama":"Plastik Tanggung DR @100","satuan":"Pack","harga_beli":25000.0,"harga_jual":28750.0},{"kode_sup":"G-BP48A","nama":"Tutup Cembung Tebal","satuan":"Pcs","harga_beli":300.0,"harga_jual":414.0},{"kode_sup":"G-BP49A","nama":"Tutup Datar Oval","satuan":"Pcs","harga_beli":290.0,"harga_jual":368.0},{"kode_sup":"G-BP50A","nama":"Sendok Steril @100","satuan":"Pack","harga_beli":23956.0,"harga_jual":30475.0},{"kode_sup":"G-BP51A","nama":"Garpu Steril @100","satuan":"Pack","harga_beli":27227.0,"harga_jual":31311.0},{"kode_sup":"G-BP52A","nama":"Plastik Kecil @100","satuan":"Pack","harga_beli":17000.0,"harga_jual":21600.0},{"kode_sup":"G-BP52B","nama":"Plastik Kecil @100","satuan":"Pack","harga_beli":16500.0,"harga_jual":21600.0},{"kode_sup":"G-BP53A","nama":"Plastik Tanggung @100","satuan":"Pack","harga_beli":17000.0,"harga_jual":21600.0},{"kode_sup":"G-BP53B","nama":"Plastik Tanggung @100","satuan":"Pack","harga_beli":16500.0,"harga_jual":21600.0},{"kode_sup":"G-BP54A","nama":"Plastik Kecil","satuan":"Pack","harga_beli":4200.0,"harga_jual":6900.0},{"kode_sup":"G-BP55A","nama":"Plastik Tanggung","satuan":"Pack","harga_beli":4200.0,"harga_jual":6900.0},{"kode_sup":"G-BP56A","nama":"Plastik Besar Putih","satuan":"Pack","harga_beli":15500.0,"harga_jual":17825.0},{"kode_sup":"G-BP57A","nama":"Plastik T","satuan":"Pack","harga_beli":7500.0,"harga_jual":8625.0},{"kode_sup":"G-BP58A","nama":"Sedotan Steril @250","satuan":"Pack","harga_beli":6250.0,"harga_jual":9030.0},{"kode_sup":"G-BP59A","nama":"Tissu Makan","satuan":"Pcs","harga_beli":3167.0,"harga_jual":3645.0},{"kode_sup":"G-BP60A","nama":"Tissu Gulung","satuan":"Pcs","harga_beli":2100.0,"harga_jual":2588.0},{"kode_sup":"G-BP60B","nama":"Tissu Gulung","satuan":"Pcs","harga_beli":1917.0,"harga_jual":2588.0},{"kode_sup":"G-BP61A","nama":"Nota Pesanan dr","satuan":"Pcs","harga_beli":9250.0,"harga_jual":10638.0},{"kode_sup":"G-BP62A","nama":"Nota Pesanan ab","satuan":"Pcs","harga_beli":9250.0,"harga_jual":10638.0},{"kode_sup":"G-BP63A","nama":"Nota Pesanan gepsu","satuan":"Pcs","harga_beli":9250.0,"harga_jual":10638.0},{"kode_sup":"G-BP64A","nama":"Nota Pesanan has","satuan":"Pcs","harga_beli":9250.0,"harga_jual":10638.0},{"kode_sup":"G-BP65A","nama":"Plastik Sampah","satuan":"Pack","harga_beli":10000.0,"harga_jual":13800.0},{"kode_sup":"G-BP66A","nama":"Plastik 14x35","satuan":"Pack","harga_beli":8000.0,"harga_jual":12075.0},{"kode_sup":"G-BP67A","nama":"Plastik Klip 10x15","satuan":"Pack","harga_beli":11000.0,"harga_jual":11500.0},{"kode_sup":"G-BP68A","nama":"Cup Saos Keju","satuan":"Pcs","harga_beli":93.0,"harga_jual":115.0},{"kode_sup":"G-BP69G","nama":"Alas box","satuan":"Pcs","harga_beli":22.0,"harga_jual":63.0},{"kode_sup":"G-BP70A","nama":"Karet","satuan":"Pack","harga_beli":7500.0,"harga_jual":8050.0},{"kode_sup":"G-BP71A","nama":"Kertas Kasir","satuan":"Roll","harga_beli":2700.0,"harga_jual":4370.0},{"kode_sup":"G-BP72A","nama":"Sendok Ice Cream Steril","satuan":"Pack","harga_beli":9013.0,"harga_jual":11615.0},{"kode_sup":"G-BP73A","nama":"Thinwall Ice Cream","satuan":"Pcs","harga_beli":600.0,"harga_jual":788.0},{"kode_sup":"G-BP74A","nama":"Cup Sealer @750 pcs","satuan":"Roll","harga_beli":27200.0,"harga_jual":31500.0},{"kode_sup":"G-BP75A","nama":"Cup Sealer @500 pcs","satuan":"Roll","harga_beli":20500.0,"harga_jual":24000.0},{"kode_sup":"G-BP76A","nama":"Paper Bowl","satuan":"pcs","harga_beli":1040.0,"harga_jual":1127.0},{"kode_sup":"G-BP77A","nama":"Paper cup +tutup+sedotan","satuan":"pcs","harga_beli":1105.0,"harga_jual":1271.0},{"kode_sup":"G-BP78A","nama":"Cup Sambal 35ml","satuan":"Pcs","harga_beli":215.0,"harga_jual":368.0},{"kode_sup":"G-BP78B","nama":"Cup Sambal 35ml","satuan":"Pcs","harga_beli":300.0,"harga_jual":368.0},{"kode_sup":"G-BP79A","nama":"Paper Cup Kulit 6,5 oz","satuan":"Pcs","harga_beli":220.0,"harga_jual":529.0},{"kode_sup":"G-BP80A","nama":"Kertas Nasi Delicious","satuan":"Pcs","harga_beli":140.0,"harga_jual":165.0},{"kode_sup":"G-BP81A","nama":"Tray Nasi Delicious","satuan":"Pcs","harga_beli":400.0,"harga_jual":500.0},{"kode_sup":"G-BP82A","nama":"Paperbag Kentang Delicious","satuan":"Pcs","harga_beli":118.0,"harga_jual":136.0},{"kode_sup":"G-BSN01A","nama":"Pembersih Tangan","satuan":"Liter","harga_beli":9600.0,"harga_jual":17933.0},{"kode_sup":"G-BSN02A","nama":"Pembersih Piring","satuan":"Pouch","harga_beli":7380.0,"harga_jual":12306.0},{"kode_sup":"G-BSN03A","nama":"Pembersih Lantai","satuan":"Liter","harga_beli":8600.0,"harga_jual":10580.0},{"kode_sup":"G-BSN04A","nama":"Pembersih Kaca","satuan":"Pouch","harga_beli":3209.0,"harga_jual":4400.0},{"kode_sup":"G-BSN05A","nama":"Spons Kawat","satuan":"Pcs","harga_beli":830.0,"harga_jual":1610.0},{"kode_sup":"G-BSN06A","nama":"Sabun Colek","satuan":"Bks","harga_beli":4350.0,"harga_jual":5118.0},{"kode_sup":"G-BI01A","nama":"Mug","satuan":"Pcs","harga_beli":20000.0,"harga_jual":23000.0},{"kode_sup":"G-BI02A","nama":"Seragam Laki2","satuan":"Pcs","harga_beli":100000.0,"harga_jual":115000.0},{"kode_sup":"G-BI03A","nama":"Seragam Perempuan","satuan":"Pcs","harga_beli":105000.0,"harga_jual":121000.0},{"kode_sup":"G-BI04A","nama":"Lampu Warmer","satuan":"Pcs","harga_beli":17000.0,"harga_jual":20000.0}],"packing_sup":[{"kode_sup":"P-BU01A","nama":"Tepung LM","satuan":"Ball","harga_beli":222500.0},{"kode_sup":"P-BU01B","nama":"Tepung LM","satuan":"Ball","harga_beli":182500.0},{"kode_sup":"P-BU02A","nama":"Tepung Tulip","satuan":"Ball","harga_beli":214250.0},{"kode_sup":"P-BU03A","nama":"Tepung Bumbu Premix \\"ASP\\"","satuan":"Kg","harga_beli":32000.0},{"kode_sup":"P-BU04P","nama":"Tepung Premix","satuan":"Kg","harga_beli":15120.0},{"kode_sup":"P-BU05P","nama":"Tepung Premix Tulip","satuan":"Kg","harga_beli":13866.0},{"kode_sup":"P-BU06A","nama":"Gula","satuan":"Ball","harga_beli":842500.0},{"kode_sup":"P-BU07P","nama":"Gula Kiloan","satuan":"Kg","harga_beli":16850.0},{"kode_sup":"P-BK01A","nama":"OREO Pack","satuan":"Pack","harga_beli":53000.0},{"kode_sup":"P-BK02A","nama":"Golden Fill Strawbery","satuan":"Pack","harga_beli":48000.0},{"kode_sup":"P-BK03P","nama":"Golden Fill Strawbery Porsi","satuan":"Bks","harga_beli":12500.0},{"kode_sup":"P-BK04A","nama":"Saos Hot BBQ","satuan":"Pack","harga_beli":17400.0},{"kode_sup":"P-BK05P","nama":"Saos Hot BBQ 40 gr","satuan":"Porsi","harga_beli":1560.0},{"kode_sup":"P-BK06P","nama":"Saos Hot BBQ 50 gr","satuan":"Porsi","harga_beli":1920.0},{"kode_sup":"P-BK07A","nama":"Saus Volcano lvl 2","satuan":"Pack","harga_beli":39167.0},{"kode_sup":"P-BK08P","nama":"Saus Volcano lvl 2","satuan":"Porsi","harga_beli":1650.0},{"kode_sup":"P-BK09A","nama":"Saus Volcano lvl 3","satuan":"Pack","harga_beli":39167.0},{"kode_sup":"P-BK10P","nama":"Saus Volcano lvl 3","satuan":"Porsi","harga_beli":1650.0},{"kode_sup":"P-BM01P","nama":"Kopi Hitam","satuan":"Porsi","harga_beli":1200.0},{"kode_sup":"P-BM02A","nama":"Bubble Time Strawberry","satuan":"Pack","harga_beli":24117.0},{"kode_sup":"P-BM03P","nama":"Bubble Time Strawberry","satuan":"Porsi","harga_beli":1940.0},{"kode_sup":"P-BM04A","nama":"Royal Choco","satuan":"Pack","harga_beli":70000.0},{"kode_sup":"P-BM05P","nama":"Royal Choco","satuan":"Porsi","harga_beli":1083.0},{"kode_sup":"P-BS01A","nama":"Bawang Merah","satuan":"Gram","harga_beli":60.0},{"kode_sup":"P-BS02A","nama":"Bawang Putih","satuan":"Gram","harga_beli":45.0},{"kode_sup":"P-BS03A","nama":"Bawang Putih","satuan":"Gram","harga_beli":35.0},{"kode_sup":"P-BS04A","nama":"Daun Jeruk","satuan":"Gram","harga_beli":60.0},{"kode_sup":"P-BS05A","nama":"Sereh","satuan":"Gram","harga_beli":20.0},{"kode_sup":"P-BS06A","nama":"Bombay","satuan":"Gram","harga_beli":30.0},{"kode_sup":"P-BS07A","nama":"Cabe Geprek / Matah Segar","satuan":"Gram","harga_beli":80.0},{"kode_sup":"P-BS08B","nama":"Cabe Geprek / Matah Segar","satuan":"Gram","harga_beli":64.0},{"kode_sup":"P-BS09P","nama":"Geprek 16 gr","satuan":"Porsi","harga_beli":1903.0},{"kode_sup":"P-BS10P","nama":"Geprek NEW 16 gr","satuan":"Porsi","harga_beli":1903.0},{"kode_sup":"P-BS11P","nama":"Sambal Matah","satuan":"Bks","harga_beli":2263.0},{"kode_sup":"P-BF01A","nama":"Gula Aren Literan","satuan":"Botol","harga_beli":58000.0},{"kode_sup":"P-BF02P","nama":"Gula Aren Porsi 25 gr","satuan":"Porsi","harga_beli":1250.0},{"kode_sup":"P-BF03A","nama":"Kentang Dus","satuan":"Dus","harga_beli":300000.0},{"kode_sup":"P-BF03B","nama":"Kentang Dus","satuan":"Dus","harga_beli":312000.0},{"kode_sup":"P-BF04A","nama":"Kentang ( 2.5 kg )","satuan":"Pack","harga_beli":52500.0},{"kode_sup":"P-BF05A","nama":"Kentang (2 kg)","satuan":"Pack","harga_beli":54000.0},{"kode_sup":"P-BF06A","nama":"Kentang 90 gr","satuan":"Porsi","harga_beli":3150.0},{"kode_sup":"P-BF07A","nama":"Lafonte Spagheti Sedani","satuan":"Pack","harga_beli":20750.0},{"kode_sup":"P-BF08P","nama":"Lafonte Spagheti Sedani NEW","satuan":"Porsi","harga_beli":2215.0},{"kode_sup":"P-BF09A","nama":"Saus Bolognaise","satuan":"Pack","harga_beli":17292.0},{"kode_sup":"P-BF10P","nama":"Saus Bolognaise Mix","satuan":"Porsi","harga_beli":2437.0},{"kode_sup":"P-BF11A","nama":"Sayur Frozen","satuan":"Pack","harga_beli":55000.0},{"kode_sup":"P-BF12P","nama":"Sayur Frozen","satuan":"Porsi","harga_beli":884.0},{"kode_sup":"P-BF13A","nama":"Saus Keju","satuan":"Pack","harga_beli":38850.0},{"kode_sup":"P-BF14P","nama":"Saus Keju Porsi","satuan":"Porsi","harga_beli":2331.0},{"kode_sup":"P-BF15P","nama":"Saos AMP Mix","satuan":"Porsi","harga_beli":3458.0},{"kode_sup":"P-BF16A","nama":"Saus Teriyaki Saori","satuan":"Botol","harga_beli":52211.0},{"kode_sup":"P-BF17P","nama":"Saus Teriyaki Saori Porsi","satuan":"Porsi","harga_beli":2242.0},{"kode_sup":"P-BF18A","nama":"Saus BBQ DELMONTE","satuan":"Pack","harga_beli":14150.0},{"kode_sup":"P-BF19P","nama":"Saos BBQ Mix","satuan":"Porsi","harga_beli":3984.0},{"kode_sup":"P-BF20P","nama":"Saus BBQ Rice Box","satuan":"Porsi","harga_beli":1992.0},{"kode_sup":"P-BF21P","nama":"Gula","satuan":"Kg","harga_beli":16850.0},{"kode_sup":"P-BF22A","nama":"Maezena","satuan":"Kg","harga_beli":18595.0},{"kode_sup":"P-BF23A","nama":"Cabe Kompan","satuan":"Derigen","harga_beli":164588.0},{"kode_sup":"P-BF24A","nama":"Tomat Kompan","satuan":"Derigen","harga_beli":80000.0},{"kode_sup":"P-BPG01A","nama":"PE 7X20","satuan":"Pack","harga_beli":8800.0},{"kode_sup":"P-BPG02A","nama":"PE 10X20","satuan":"Pack","harga_beli":8000.0},{"kode_sup":"P-BPG03A","nama":"PE 14X35","satuan":"Pack","harga_beli":8600.0},{"kode_sup":"P-BPG04A","nama":"PE 20X40","satuan":"Pack","harga_beli":8600.0},{"kode_sup":"P-BPG05A","nama":"PP 7x 12 (0,6)","satuan":"Pack","harga_beli":11765.0}]}'


def cari_file_excel(path_arg: str):
    if path_arg and os.path.isfile(path_arg):
        return path_arg
    script_dir = os.path.dirname(os.path.abspath(__file__))
    kandidat = [
        path_arg,
        os.path.join(script_dir, DEFAULT_EXCEL_NAME),
        os.path.join(script_dir, "DATA MASTER.xlsx"),
        DEFAULT_EXCEL_NAME,
        "DATA MASTER.xlsx",
        os.path.join(os.path.expanduser("~"), "Downloads", DEFAULT_EXCEL_NAME),
        os.path.join(os.path.expanduser("~"), "Downloads", "DATA MASTER.xlsx"),
    ]
    for k in kandidat:
        if k and os.path.isfile(k):
            return k
    return None


def baca_key(path_key: str) -> str:
    if not os.path.isfile(path_key):
        raise FileNotFoundError(
            f"Berkas kunci otorisasi tidak ditemukan di {path_key}. "
            "Pastikan C:\\opt\\key.txt tersedia sesuai AGENTS.md."
        )
    with open(path_key, "r", encoding="utf-8-sig") as f:
        k = f.read().strip()
    if not k:
        raise ValueError(f"Berkas {path_key} kosong.")
    return k


def baca_xlsx_stdlib(xlsx_path: str) -> dict:
    """Membaca seluruh sheet .xlsx murni dengan zipfile + ElementTree bawaan Python."""
    ns = {"main": "http://schemas.openxmlformats.org/spreadsheetml/2006/main"}
    rel_attr = "{http://schemas.openxmlformats.org/officeDocument/2006/relationships}id"
    with zipfile.ZipFile(xlsx_path, "r") as z:
        shared = []
        if "xl/sharedStrings.xml" in z.namelist():
            root_ss = ET.fromstring(z.read("xl/sharedStrings.xml"))
            for si in root_ss.findall("main:si", ns):
                shared.append("".join(t.text or "" for t in si.findall(".//main:t", ns)))

        wb = ET.fromstring(z.read("xl/workbook.xml"))
        rels = ET.fromstring(z.read("xl/_rels/workbook.xml.rels"))
        rel_map = {rel.attrib["Id"]: rel.attrib["Target"] for rel in rels}

        sheets = {}
        for sh in wb.findall(".//main:sheet", ns):
            name = sh.attrib["name"]
            target = rel_map[sh.attrib[rel_attr]].lstrip("/")
            if not target.startswith("xl/"):
                target = "xl/" + target
            root_sh = ET.fromstring(z.read(target))
            rows_out = []
            for row_el in root_sh.findall(".//main:sheetData/main:row", ns):
                row_dict = {}
                max_col = -1
                for c in row_el.findall("main:c", ns):
                    ref = c.attrib.get("r", "")
                    col_letters = "".join(ch for ch in ref if ch.isalpha())
                    col_idx = 0
                    for ch in col_letters:
                        col_idx = col_idx * 26 + (ord(ch.upper()) - ord("A") + 1)
                    col_idx -= 1
                    if col_idx > max_col:
                        max_col = col_idx
                    ctype = c.attrib.get("t", "")
                    v_el = c.find("main:v", ns)
                    is_el = c.find("main:is", ns)
                    val = ""
                    if ctype == "s" and v_el is not None and v_el.text is not None:
                        val = shared[int(v_el.text)]
                    elif ctype == "inlineStr" and is_el is not None:
                        val = "".join(t.text or "" for t in is_el.findall(".//main:t", ns))
                    elif v_el is not None and v_el.text is not None:
                        val = v_el.text
                    row_dict[col_idx] = val
                if max_col >= 0:
                    rows_out.append([row_dict.get(i, "") for i in range(max_col + 1)])
            sheets[name] = rows_out
        return sheets


def ke_float(v):
    if v is None:
        return None
    s = str(v).strip().replace(",", ".")
    if not s:
        return None
    try:
        val = float(s)
        return val if val == val else None
    except ValueError:
        return None


def norm_teks(s: str) -> str:
    if not s:
        return ""
    s = str(s).lower().strip()
    s = re.sub(r"[\"']", "", s)
    s = re.sub(r"\s+", " ", s)
    return s


def kode_induk_gudang(kode_supplier: str) -> str:
    k = str(kode_supplier or "").strip().upper()
    m = re.match(r"^(G-[A-Z]+\d+)[A-Z]?$", k)
    return m.group(1) if m else k


def deteksi_brand_toko(nama_toko: str) -> str:
    n = norm_teks(nama_toko)
    if n.startswith("dr ") or " delicious" in n:
        return "dr"
    if n.startswith("ab ") or "ab chicken" in n:
        return "ab"
    if "gepsu" in n:
        return "gepsu"
    if n.startswith("has ") or " has" in n:
        return "has"
    return "dr"


def panggil_api_db(api_url: str, key: str, sql: str, write: bool = False, max_rows: int = 1800, timeout_sec: int = 90) -> dict:
    payload = {
        "action": "server_db_query",
        "key": key,
        "operation": "execute" if write else "query",
        "sql": sql,
        "timeoutSeconds": timeout_sec,
    }
    if write:
        payload["allowWrite"] = "true"
    else:
        payload["maxRows"] = max_rows

    req = urllib.request.Request(
        api_url,
        data=json.dumps(payload).encode("utf-8"),
        headers={
            "Content-Type": "application/json; charset=UTF-8",
            "Accept": "application/json",
            "User-Agent": "AIS-DKB-HPP-BatchUploader/2.1",
        },
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout_sec + 15) as resp:
            raw = resp.read().decode("utf-8", errors="replace")
    except urllib.error.HTTPError as e:
        err_body = e.read().decode("utf-8", errors="replace") if e.fp else ""
        raise RuntimeError(f"HTTP {e.code} dari {api_url}: {err_body[:400]}")
    except Exception as e:
        raise RuntimeError(f"Gagal menghubungi {api_url}: {e}")

    try:
        hasil = json.loads(raw)
    except Exception:
        raise RuntimeError(f"Respons server bukan JSON valid: {raw[:400]}")

    if str(hasil.get("status")) != "00":
        desc = hasil.get("description") or hasil.get("message") or str(hasil)
        raise RuntimeError(f"API menolak request (status={hasil.get('status')}): {desc}")
    return hasil


def pilih_harga(list_beli: list, list_jual: list, mode_harga: str) -> float:
    if mode_harga == "jual_gudang" and list_jual:
        return min(list_jual)
    if mode_harga == "beli_avg" and list_beli:
        return sum(list_beli) / len(list_beli)
    return min(list_beli) if list_beli else (min(list_jual) if list_jual else 0.0)


def ekstrak_raw_dari_xlsx(excel_path: str) -> dict:
    sheets = baca_xlsx_stdlib(excel_path)
    konversi = {}
    for r in sheets.get("KONVERSI SATUAN TOKO", []):
        kd = str(r[0] if len(r) > 0 else "").strip().upper()
        if not re.match(r"^[GP]-[A-Z]+\d+$", kd):
            continue
        nama = str(r[1] if len(r) > 1 else "").strip()
        if kd == "G-BP32" and nama.lower() == "rice box dr":
            nama = "Rice Box Ab"
        sp = str(r[2] if len(r) > 2 else "").strip()
        st = str(r[3] if len(r) > 3 else "").strip() or sp
        fk = ke_float(r[4] if len(r) > 4 else None)
        konversi[kd] = {
            "nama": nama,
            "satuan_pusat": sp,
            "satuan_toko": st,
            "faktor": fk if (fk and fk > 0) else 1.0,
        }

    packing_master = {}
    for r in sheets.get("PACKING", []):
        kd = str(r[0] if len(r) > 0 else "").strip().upper()
        if re.match(r"^P-[A-Z]+\d+$", kd):
            packing_master[kd] = {
                "nama": str(r[1] if len(r) > 1 else "").strip(),
                "satuan": str(r[2] if len(r) > 2 else "").strip(),
            }

    gudang_sup = []
    for idx, r in enumerate(sheets.get("KODE SUPPLIER GUDANG", [])):
        if idx == 0:
            continue
        kd = str(r[0] if len(r) > 0 else "").strip().upper()
        if re.match(r"^G-[A-Z]+\d+[A-Z]?$", kd):
            hb = ke_float(r[4] if len(r) > 4 else None)
            hj = ke_float(r[5] if len(r) > 5 else None)
            if (hb and hb > 0) or (hj and hj > 0):
                gudang_sup.append({
                    "kode_sup": kd,
                    "nama": str(r[1] if len(r) > 1 else "").strip(),
                    "satuan": str(r[2] if len(r) > 2 else "").strip(),
                    "harga_beli": round(hb, 6) if hb else 0.0,
                    "harga_jual": round(hj, 6) if hj else 0.0,
                })

    packing_sup = []
    for r in sheets.get("KODE SUPPLIER PACKING", []):
        kd = str(r[0] if len(r) > 0 else "").strip().upper()
        if re.match(r"^P-[A-Z]+\d+[A-Z]?$", kd):
            hb = ke_float(r[4] if len(r) > 4 else None)
            if hb and hb > 0:
                packing_sup.append({
                    "kode_sup": kd,
                    "nama": str(r[1] if len(r) > 1 else "").strip(),
                    "satuan": str(r[2] if len(r) > 2 else "").strip(),
                    "harga_beli": round(hb, 6),
                })

    return {
        "konversi": konversi,
        "packing_master": packing_master,
        "gudang_sup": gudang_sup,
        "packing_sup": packing_sup,
    }


def bangun_kamus_harga(raw_cat: dict, mode_harga: str = "beli_min") -> dict:
    konversi_per_kode = raw_cat["konversi"]
    g_beli = defaultdict(list)
    g_jual = defaultdict(list)
    g_meta = {}
    per_kode = {}
    per_nama = defaultdict(list)

    for row in raw_cat["gudang_sup"]:
        kd_sup = row["kode_sup"]
        kd_base = kode_induk_gudang(kd_sup)
        nama = row["nama"]
        sat = row["satuan"]
        hb = float(row.get("harga_beli") or 0)
        hj = float(row.get("harga_jual") or 0)
        if hb > 0:
            g_beli[kd_base].append(hb)
            g_beli[kd_sup].append(hb)
        if hj > 0:
            g_jual[kd_base].append(hj)
            g_jual[kd_sup].append(hj)
        if nama:
            g_meta[kd_sup] = {"nama": nama, "satuan_pusat": sat}
            if kd_base not in g_meta:
                g_meta[kd_base] = {"nama": nama, "satuan_pusat": sat}

    for kd in sorted(set(list(g_beli.keys()) + list(g_jual.keys()))):
        hp = pilih_harga(g_beli.get(kd, []), g_jual.get(kd, []), mode_harga)
        if hp <= 0:
            continue
        kd_base = kode_induk_gudang(kd)
        konv = konversi_per_kode.get(kd_base, {})
        nama = g_meta.get(kd, {}).get("nama") or konv.get("nama", "")
        sat_p = konv.get("satuan_pusat") or g_meta.get(kd, {}).get("satuan_pusat", "")
        sat_t = konv.get("satuan_toko") or sat_p
        faktor = float(konv.get("faktor", 1.0) or 1.0)
        ht = hp / faktor if faktor > 0 else hp
        ent = {
            "kode": kd,
            "nama": nama,
            "nama_norm": norm_teks(nama),
            "satuan_pusat": sat_p,
            "satuan_toko": sat_t,
            "faktor": faktor,
            "harga_pusat": round(hp, 6),
            "harga_toko": round(ht, 6),
        }
        per_kode[kd] = ent
        if kd == kd_base and ent["nama_norm"]:
            per_nama[ent["nama_norm"]].append(ent)

    p_beli_by_sup = defaultdict(list)
    p_beli_by_name_sat = defaultdict(list)
    p_beli_by_name = defaultdict(list)
    p_meta_sup = {}

    for row in raw_cat["packing_sup"]:
        kd_sup = row["kode_sup"]
        nama = row["nama"]
        sat = row["satuan"]
        hb = float(row.get("harga_beli") or 0)
        if hb > 0:
            p_beli_by_sup[kd_sup].append(hb)
            p_meta_sup[kd_sup] = {"nama": nama, "satuan": sat}
            nn = norm_teks(nama)
            if nn:
                p_beli_by_name_sat[(nn, norm_teks(sat))].append(hb)
                p_beli_by_name[nn].append(hb)

    for kd_sup, list_hb in p_beli_by_sup.items():
        hp = pilih_harga(list_hb, [], mode_harga)
        info = p_meta_sup[kd_sup]
        ent = {
            "kode": kd_sup,
            "nama": info["nama"],
            "nama_norm": norm_teks(info["nama"]),
            "satuan_pusat": info["satuan"],
            "satuan_toko": info["satuan"],
            "faktor": 1.0,
            "harga_pusat": round(hp, 6),
            "harga_toko": round(hp, 6),
        }
        per_kode[kd_sup] = ent
        if ent["nama_norm"] and ent["nama_norm"] not in per_nama:
            per_nama[ent["nama_norm"]].append(ent)

    for kd_pk, info_pk in raw_cat["packing_master"].items():
        nama = info_pk["nama"]
        sat = info_pk["satuan"]
        nn = norm_teks(nama)
        kandidat_hb = p_beli_by_name_sat.get((nn, norm_teks(sat))) or p_beli_by_name.get(nn, [])
        if kandidat_hb:
            hp = pilih_harga(kandidat_hb, [], mode_harga)
            per_kode[kd_pk] = {
                "kode": kd_pk,
                "nama": nama,
                "nama_norm": nn,
                "satuan_pusat": sat,
                "satuan_toko": sat,
                "faktor": 1.0,
                "harga_pusat": round(hp, 6),
                "harga_toko": round(hp, 6),
            }

    return {"per_kode": per_kode, "per_nama": per_nama}


ALIAS_RESEP_KE_KODE = {
    "beras": {"default": "G-BU01"},
    "beras premium": {"default": "G-BU01"},
    "tepung breader mix": {"default": "G-BU03"},
    "tepung breader": {"default": "G-BU03"},
    "tepung breader ori kulit": {"default": "G-BU04"},
    "tepung breader ori kulit @1 kg": {"default": "G-BU04"},
    "tepung bumbu": {"default": "G-BU02"},
    "tepung premix": {"default": "P-BU04"},
    "tepung premix tulip": {"default": "P-BU05"},
    "bumbu marinasi": {"default": "G-BU05"},
    "minyak": {"default": "G-BU06"},
    "minyak goreng": {"default": "G-BU06"},
    "minyak cair botol": {"default": "G-BU06"},
    "cabe geprek": {"default": "G-BS01"},
    "cabe geprek 16 gr": {"default": "G-BS01"},
    "sambal geprek": {"default": "G-BS01"},
    "geprek 16 gr": {"default": "G-BS01"},
    "sambal matah": {"default": "G-BS04"},
    "new sambal matah": {"default": "G-BS04"},
    "cabe sachet": {"default": "G-BU07"},
    "cabe sachet dkb": {"default": "G-BU07"},
    "tomat sachet": {"default": "G-BU08"},
    "tomat sachet dkb": {"default": "G-BU08"},
    "cabe pouch": {"default": "G-BU11"},
    "tomat pouch": {"default": "G-BU12"},
    "gula cair": {"default": "G-BK01"},
    "mayones": {"default": "G-BK02"},
    "mayones 1 kg": {"default": "G-BK02"},
    "mayonaise": {"default": "G-BK02"},
    "keju blok": {"default": "G-BK03"},
    "keju parut": {"default": "G-BK03"},
    "teh tong jie": {"default": "G-BK04"},
    "teh tong jie 40 gr": {"default": "G-BK04"},
    "keju slice": {"default": "G-BK05"},
    "black biscuit crumb": {"default": "G-BK06"},
    "black biscuit crumb 250 gr": {"default": "G-BK06"},
    "oreo crumb": {"default": "G-BK06"},
    "goldenfill strawbery": {"default": "G-BK07"},
    "goldenfill strawbery 250 gr": {"default": "G-BK07"},
    "golden fill strawbery": {"default": "G-BK07"},
    "sasa": {"default": "G-BK08"},
    "sasa 100 gr": {"default": "G-BK08"},
    "garam": {"default": "G-BK09"},
    "mie instan": {"default": "G-BK10"},
    "saos hot": {"default": "G-BK11"},
    "saos hot porsi": {"default": "G-BK11"},
    "saos hot 5 gr": {"default": "G-BK12"},
    "saos hot bbq 40 gr": {"default": "G-BK13"},
    "saos hot bbq spicy 40 gr": {"default": "G-BK13"},
    "saos hot bbq 50 gr": {"default": "G-BK14"},
    "saos hot bbq spicy 50 gr": {"default": "G-BK14"},
    "saos volcano lv 2": {"default": "G-BK15"},
    "saus volcano lvl 2": {"default": "G-BK15"},
    "saos volcano lv 3": {"default": "G-BK16"},
    "saus volcano lvl 3": {"default": "G-BK16"},
    "susu skm": {"default": "G-BK17"},
    "telur": {"default": "G-BK18"},
    "timun": {"default": "G-BS02"},
    "timun 500 gr": {"default": "G-BS02"},
    "lettuce": {"default": "G-BS03"},
    "lettuce utuh": {"default": "G-BS03"},
    "selada": {"default": "G-BS03"},
    "lemon tea": {"default": "G-BM01"},
    "lemon tea sachet": {"default": "G-BM01"},
    "orange sachet": {"default": "G-BM02"},
    "matcha latte": {"default": "G-BM03"},
    "cappucino sachet": {"default": "G-BM04"},
    "kopi caffino": {"default": "G-BM05"},
    "bubble strawberry": {"default": "G-BM06"},
    "chocolate": {"default": "G-BM07"},
    "royal choco": {"default": "G-BM07"},
    "kopi hitam": {"default": "G-BM08"},
    "perasa milken royal choco": {"default": "G-BM09"},
    "perasa milken strawberry": {"default": "G-BM10"},
    "perasa milken bubble gum": {"default": "G-BM11"},
    "perasa milken vanilla": {"default": "G-BM12"},
    "soda strawbery": {"default": "G-BM13"},
    "soda strawberry": {"default": "G-BM13"},
    "teh pucuk harum": {"default": "G-BM14"},
    "fruity botol": {"default": "G-BM15"},
    "teh kotak": {"default": "G-BM16"},
    "teh kotak 250 ml": {"default": "G-BM16"},
    "susu full cream": {"default": "G-BM17"},
    "susu coklat": {"default": "G-BM18"},
    "susu strawberry": {"default": "G-BM19"},
    "air mineral": {"default": "G-BM20"},
    "air mineral 600 ml": {"default": "G-BM20"},
    "roti bun reguler": {"default": "G-BF01"},
    "roti bun": {"default": "G-BF01"},
    "roti bun mini": {"default": "G-BF02"},
    "nugget stik": {"default": "G-BF03"},
    "nugget burger reguler": {"default": "G-BF04"},
    "nugget burger mini": {"default": "G-BF05"},
    "kentang": {"default": "G-BF06"},
    "kentang 90 g": {"default": "G-BF06"},
    "kentang 90 gr": {"default": "G-BF06"},
    "kugawa original": {"default": "G-BF07"},
    "spagheti": {"default": "G-BF08"},
    "spagheti porsi": {"default": "G-BF08"},
    "chicken steak": {"default": "G-BF09"},
    "chicken popcorn": {"default": "G-BF10"},
    "sayur frozen": {"default": "G-BF11"},
    "saus keju": {"default": "G-BF12"},
    "saus keju porsi": {"default": "G-BF12"},
    "cireng ayam": {"default": "G-BF13"},
    "saos amp mix": {"default": "G-BF14"},
    "saus amp mix": {"default": "G-BF14"},
    "saos teriyaki mix": {"default": "G-BF15"},
    "saus teriyaki": {"default": "G-BF15"},
    "saos bbq mix": {"default": "G-BF16"},
    "saus bbq mix": {"default": "G-BF16"},
    "saos bbq rice box": {"default": "G-BF17"},
    "saos bolognaise mix": {"default": "G-BF18"},
    "saus bolognaise mix": {"default": "G-BF18"},
    "ice cream 8 liter": {"default": "G-BF19"},
    "ice cream": {"default": "G-BF19"},
    "mentega": {"default": "G-BF20"},
    "mentega 500 gr": {"default": "G-BF20"},
    "susu pasteurisasi": {"default": "G-BF21"},
    "gula aren": {"default": "G-BF22"},
    "gula aren 25 gr": {"default": "G-BF22"},
    "kaki naga": {"default": "G-BF23"},
    "beef patties": {"default": "G-BF24"},
    "risol ori": {"default": "G-BF25"},
    "risol hot": {"default": "G-BF26"},
    "bebek ungkep": {"default": "G-BF27"},
    "bebek ungkep 0,9": {"default": "G-BF27"},
    "bumbu hitam": {"default": "G-BF28"},
    "paperbag ayam": {"dr": "G-BP01", "ab": "G-BP02", "gepsu": "G-BP03", "has": "G-BP04", "default": "G-BP01"},
    "paperbag kentang": {"dr": "G-BP05", "ab": "G-BP06", "gepsu": "G-BP07", "has": "G-BP08", "default": "G-BP05"},
    "box all in one": {"dr": "G-BP09", "ab": "G-BP10", "gepsu": "G-BP11", "has": "G-BP12", "default": "G-BP09"},
    "box snack": {"dr": "G-BP13", "ab": "G-BP14", "gepsu": "G-BP15", "has": "G-BP16", "default": "G-BP13"},
    "kertas nasi": {"dr": "G-BP17", "ab": "G-BP18", "gepsu": "G-BP19", "has": "G-BP20", "default": "G-BP17"},
    "kertas nasi polos": {"default": "G-BP21"},
    "kertas burger": {"default": "G-BP22"},
    "tray nasi": {"dr": "G-BP23", "ab": "G-BP24", "gepsu": "G-BP25", "has": "G-BP26", "default": "G-BP23"},
    "tray snack": {"dr": "G-BP27", "ab": "G-BP28", "gepsu": "G-BP29", "has": "G-BP30", "default": "G-BP27"},
    "rice box": {"dr": "G-BP31", "ab": "G-BP32", "gepsu": "G-BP33", "has": "G-BP34", "default": "G-BP31"},
    "box family": {"dr": "G-BP36", "ab": "G-BP35", "default": "G-BP35"},
    "box telur dadar geprek": {"default": "G-BP37"},
    "gelas 16": {"dr": "G-BP38", "ab": "G-BP39", "gepsu": "G-BP40", "has": "G-BP41", "default": "G-BP38"},
    "gelas 16 oz": {"dr": "G-BP38", "ab": "G-BP39", "gepsu": "G-BP40", "has": "G-BP41", "default": "G-BP38"},
    "gelas 12": {"dr": "G-BP42", "ab": "G-BP43", "gepsu": "G-BP44", "has": "G-BP45", "default": "G-BP42"},
    "gelas 12 oz": {"dr": "G-BP42", "ab": "G-BP43", "gepsu": "G-BP44", "has": "G-BP45", "default": "G-BP42"},
    "plastik kecil": {"dr": "G-BP46", "ab": "G-BP52", "default": "G-BP46"},
    "plastik tanggung": {"dr": "G-BP47", "ab": "G-BP53", "default": "G-BP47"},
    "plastik besar putih": {"default": "G-BP56"},
    "tutup cembung": {"default": "G-BP48"},
    "tutup cembung tebal": {"default": "G-BP48"},
    "tutup datar": {"default": "G-BP49"},
    "tutup datar oval": {"default": "G-BP49"},
    "sendok steril": {"default": "G-BP50"},
    "sendok": {"default": "G-BP50"},
    "garpu steril": {"default": "G-BP51"},
    "sedotan steril": {"default": "G-BP58"},
    "sedotan": {"default": "G-BP58"},
    "tissu makan": {"default": "G-BP59"},
    "tisu makan": {"default": "G-BP59"},
    "cup saos keju": {"default": "G-BP68"},
    "alas box": {"default": "G-BP69"},
    "sendok ice cream": {"default": "G-BP72"},
    "sendok ice cream steril": {"default": "G-BP72"},
    "thinwall ice cream": {"default": "G-BP73"},
    "paper bowl": {"default": "G-BP76"},
    "paper cup +tutup+sedotan": {"default": "G-BP77"},
    "cup sambal": {"default": "G-BP78"},
    "cup sambal 35ml": {"default": "G-BP78"},
    "paper cup kulit": {"default": "G-BP79"},
    "paper cup kulit 6,5 oz": {"default": "G-BP79"},
}

FALLBACK_RPA_AYAM = {
    "ayam marinasi besar": 5400.0,
    "ayam frozen besar": 5400.0,
    "ayam besar": 5400.0,
    "ayam marinasi kecil": 3900.0,
    "ayam frozen kecil": 3900.0,
    "ayam kecil": 3900.0,
}


def format_angka_resep(val: float):
    if abs(val - round(val)) < 1e-6:
        return int(round(val))
    return round(val, 4)


def sql_literal_str(s: str) -> str:
    return "'" + str(s).replace("'", "''") + "'"


def cari_entri_excel(kode_prod: str, nama_prod: str, brand_toko: str, kamus: dict):
    per_kode = kamus["per_kode"]
    per_nama = kamus["per_nama"]

    kd = str(kode_prod or "").strip().upper()
    if kd:
        if kd in per_kode:
            return per_kode[kd]
        if kd.startswith("G-"):
            kd_ind = kode_induk_gudang(kd)
            if kd_ind in per_kode:
                return per_kode[kd_ind]

    nm = norm_teks(nama_prod)
    if not nm:
        return None

    if nm in ALIAS_RESEP_KE_KODE:
        peta_brand = ALIAS_RESEP_KE_KODE[nm]
        target_kd = peta_brand.get(brand_toko) or peta_brand.get("default")
        if target_kd and target_kd in per_kode:
            return per_kode[target_kd]

    if nm in per_nama:
        return per_nama[nm][0]

    nm_brand = f"{nm} {brand_toko}"
    if nm_brand in per_nama:
        return per_nama[nm_brand][0]
    return None


def tentukan_harga_bahan_master(row_prod: dict, entri_excel: dict) -> float:
    sat_db = norm_teks(row_prod.get("satuan_nama", ""))
    sat_pusat = norm_teks(entri_excel["satuan_pusat"])
    sat_toko = norm_teks(entri_excel["satuan_toko"])
    if entri_excel["faktor"] > 1 and sat_db and sat_db == sat_pusat and sat_db != sat_toko:
        return entri_excel["harga_pusat"]
    return entri_excel["harga_toko"]


def tentukan_harga_komponen_resep(
    nama_bahan: str,
    qty: float,
    produk_bahan_row: dict,
    brand_toko: str,
    kamus: dict,
    harga_positif_per_nama: dict,
) -> tuple:
    kd_bahan = produk_bahan_row.get("kode", "") if produk_bahan_row else ""
    nm_bahan = nama_bahan or (produk_bahan_row.get("nama", "") if produk_bahan_row else "")
    entri = cari_entri_excel(kd_bahan, nm_bahan, brand_toko, kamus)
    if entri:
        if entri["faktor"] >= 100 and 0 < qty < 0.5:
            return entri["harga_pusat"], f"Excel:{entri['kode']}(pusat)"
        return entri["harga_toko"], f"Excel:{entri['kode']}"

    if produk_bahan_row and float(produk_bahan_row.get("hargabeli") or 0) > 0:
        return float(produk_bahan_row["hargabeli"]), f"DB:id={produk_bahan_row['id']}"

    nm_norm = norm_teks(nm_bahan)
    if nm_norm in harga_positif_per_nama:
        return harga_positif_per_nama[nm_norm], "DB:nama_serupa"
    if nm_norm in FALLBACK_RPA_AYAM:
        return FALLBACK_RPA_AYAM[nm_norm], "Fallback:RPA"
    for k_rpa, v_rpa in FALLBACK_RPA_AYAM.items():
        if k_rpa in nm_norm:
            return v_rpa, f"Fallback:{k_rpa}"
    return 0.0, "TIDAK_DITEMUKAN"


def tarik_semua_produk_koperasi(api_url: str, key: str) -> list:
    semua = []
    last_id = 0
    while True:
        sql = (
            "SELECT p.id, COALESCE(p.kode,'') AS kode, COALESCE(p.nama,'') AS nama, "
            "COALESCE(p.jenis_item,'') AS jenis_item, COALESCE(p.hargabeli,0) AS hargabeli, "
            "COALESCE(p.hargajual,0) AS hargajual, p.toko AS toko_id, "
            "COALESCE(t.nama,'') AS toko_nama, COALESCE(s.nama,'') AS satuan_nama, "
            "COALESCE(p.bahanbaku,'') AS bahanbaku "
            "FROM koperasi.produk p "
            "LEFT JOIN koperasi.toko t ON t.id = p.toko "
            "LEFT JOIN koperasi.satuan_produk s ON s.id = p.satuan "
            f"WHERE p.id > {last_id} "
            "ORDER BY p.id ASC LIMIT 1500"
        )
        res = panggil_api_db(api_url, key, sql, write=False, max_rows=1800)
        rows = res.get("rows") or []
        if not rows:
            break
        semua.extend(rows)
        last_id = int(rows[-1]["id"])
        print(f"  -> Membaca koperasi.produk: {len(semua)} baris (last_id={last_id})...")
        if len(rows) < 1500:
            break
    return semua


def eksekusi_batch_update_koperasi(api_url: str, key: str, daftar_update: list, ukuran_batch: int = 200) -> int:
    daftar_urut = sorted(daftar_update, key=lambda x: int(x["id"]))
    total_affected = 0
    for i in range(0, len(daftar_urut), ukuran_batch):
        chunk = daftar_urut[i : i + ukuran_batch]
        values_sql = []
        for item in chunk:
            pid = int(item["id"])
            hb = round(float(item["hargabeli"]), 2)
            bb = "NULL" if item["bahanbaku"] is None else sql_literal_str(item["bahanbaku"])
            upd_bb = "FALSE" if item["bahanbaku"] is None else "TRUE"
            values_sql.append(
                f"(CAST({pid} AS bigint), CAST({hb} AS double precision), CAST({bb} AS text), CAST({upd_bb} AS boolean))"
            )
        sql = (
            "UPDATE koperasi.produk AS p "
            "SET hargabeli = v.hb, "
            "    bahanbaku = CASE WHEN v.upd_bb THEN v.bb ELSE p.bahanbaku END, "
            "    tanggal_dirubah = NOW() "
            f"FROM (VALUES {', '.join(values_sql)}) AS v(id, hb, bb, upd_bb) "
            "WHERE p.id = v.id"
        )
        res = panggil_api_db(api_url, key, sql, write=True, timeout_sec=90)
        aff = int(res.get("affectedRows") or 0)
        total_affected += aff
        print(
            f"  [COMMIT koperasi.produk] Batch {i // ukuran_batch + 1}: "
            f"{aff} baris diperbarui (id {chunk[0]['id']}..{chunk[-1]['id']})"
        )
    return total_affected


def sinkron_schema_tenant(api_url: str, key: str, kamus: dict, apply_write: bool, timpa_bahan: bool) -> int:
    cek = panggil_api_db(
        api_url,
        key,
        "SELECT table_schema FROM information_schema.tables "
        "WHERE table_schema IN ('abchiken','dkb') AND table_name = 'produk' ORDER BY table_schema",
        write=False,
    )
    schemas = [r["table_schema"] for r in (cek.get("rows") or [])]
    total_updated = 0

    for sc in schemas:
        semua_t = []
        last_id = 0
        while True:
            res_p = panggil_api_db(
                api_url,
                key,
                f'SELECT p.id, COALESCE(p.kode,\'\') AS kode, COALESCE(p.nama,\'\') AS nama, '
                f'COALESCE(p.jenis_item,\'\') AS jenis_item, COALESCE(p.harga_beli_terakhir,0) AS hb, '
                f'COALESCE((SELECT s.nama FROM "{sc}".satuan s WHERE s.id = p.satuan_id),\'\') AS satuan_nama '
                f'FROM "{sc}".produk p WHERE p.id > {last_id} ORDER BY p.id ASC LIMIT 1500',
                write=False,
                max_rows=1800,
            )
            batch_t = res_p.get("rows") or []
            if not batch_t:
                break
            semua_t.extend(batch_t)
            last_id = int(batch_t[-1]["id"])
            if len(batch_t) < 1500:
                break

        rencana_t = []
        for r in semua_t:
            hb_lama = float(r.get("hb") or 0)
            if hb_lama > 0 and not timpa_bahan:
                continue
            ent = cari_entri_excel(r.get("kode", ""), r.get("nama", ""), "dr", kamus)
            if ent:
                hb_baru = tentukan_harga_bahan_master(r, ent)
            else:
                nm_n = norm_teks(r.get("nama", ""))
                hb_baru = FALLBACK_RPA_AYAM.get(nm_n, 0.0)
            if hb_baru > 0 and abs(hb_baru - hb_lama) > 0.005:
                rencana_t.append((int(r["id"]), round(hb_baru, 2)))

        print(f"  -> Schema tenant '{sc}.produk' (bahan baku): {len(rencana_t)} baris siap diperbarui.")
        if apply_write and rencana_t:
            rencana_t.sort(key=lambda x: x[0])
            for i in range(0, len(rencana_t), 200):
                chunk = rencana_t[i : i + 200]
                vals = ", ".join([f"(CAST({pid} AS bigint), CAST({hb} AS numeric(18,2)))" for pid, hb in chunk])
                sql_u = (
                    f'UPDATE "{sc}".produk AS p '
                    f"SET harga_beli_terakhir = v.hb, tanggal_dirubah = NOW() "
                    f"FROM (VALUES {vals}) AS v(id, hb) WHERE p.id = v.id"
                )
                r_u = panggil_api_db(api_url, key, sql_u, write=True, timeout_sec=90)
                total_updated += int(r_u.get("affectedRows") or 0)

            cek_bom = panggil_api_db(
                api_url,
                key,
                f"SELECT COUNT(*) AS n FROM information_schema.tables "
                f"WHERE table_schema = '{sc}' AND table_name = 'resep_bom_detail'",
                write=False,
            )
            if int((cek_bom.get("rows") or [{"n": 0}])[0].get("n") or 0) > 0:
                sql_rollup = (
                    f'UPDATE "{sc}".produk AS pj '
                    f"SET harga_beli_terakhir = ROUND(sub.hpp_bom, 2), tanggal_dirubah = NOW() "
                    f"FROM ("
                    f"  SELECT b.produk_jadi_id, "
                    f"         SUM(COALESCE(d.qty_per_hasil,0) * COALESCE(bh.harga_beli_terakhir,0)) "
                    f"         / NULLIF(COALESCE(b.hasil_qty,1), 0) AS hpp_bom "
                    f'  FROM "{sc}".resep_bom b '
                    f'  JOIN "{sc}".resep_bom_detail d ON d.resep_bom_id = b.id '
                    f'  JOIN "{sc}".produk bh ON bh.id = d.bahan_produk_id '
                    f"  WHERE UPPER(COALESCE(b.status,'AKTIF')) = 'AKTIF' "
                    f"  GROUP BY b.produk_jadi_id, b.hasil_qty"
                    f") AS sub "
                    f"WHERE pj.id = sub.produk_jadi_id AND sub.hpp_bom > 0 "
                    f"  AND (COALESCE(pj.harga_beli_terakhir, 0) <= 0 OR {'TRUE' if timpa_bahan else 'FALSE'})"
                )
                r_bom = panggil_api_db(api_url, key, sql_rollup, write=True, timeout_sec=90)
                aff_bom = int(r_bom.get("affectedRows") or 0)
                if aff_bom > 0:
                    print(f"  [COMMIT {sc}.produk BOM Rollup] {aff_bom} produk menu diperbarui dari resep_bom.")
                    total_updated += aff_bom
    return total_updated


def jalankan_rollback(api_url: str, key: str, file_backup: str):
    with open(file_backup, "r", encoding="utf-8") as f:
        data = json.load(f)
    print(f"Memulihkan {len(data)} baris koperasi.produk dari {file_backup}...")
    aff = eksekusi_batch_update_koperasi(api_url, key, data, ukuran_batch=200)
    print(f"Rollback selesai: {aff} baris dikembalikan.")


def main():
    parser = argparse.ArgumentParser(description="Batch Upload HPP DKB dari DATA MASTER (1).xlsx ke /Api")
    parser.add_argument("--api-url", default=DEFAULT_API_URL, help="Endpoint /Api DKB")
    parser.add_argument("--key-file", default=DEFAULT_KEY_PATH, help="Path C:\\opt\\key.txt")
    parser.add_argument("--excel", default=DEFAULT_EXCEL_NAME, help="Path DATA MASTER (1).xlsx")
    parser.add_argument(
        "--mode-harga",
        choices=["beli_min", "beli_avg", "jual_gudang"],
        default="beli_min",
        help="Sumber harga Excel: beli_min (default, selaras HPP Rp 11.036), beli_avg, atau jual_gudang",
    )
    parser.add_argument(
        "--timpa-bahan",
        action="store_true",
        help="Timpa juga HPP bahan/komponen resep yang sebelumnya sudah bernilai > 0",
    )
    parser.add_argument("--apply", action="store_true", help="Tulis perubahan ke server (tanpa ini = DRY-RUN)")
    parser.add_argument("--rollback", default="", help="Pulihkan data dari file backup_hpp_dkb_*.json")
    args = parser.parse_args()

    key = baca_key(args.key_file)
    if args.rollback:
        jalankan_rollback(args.api_url, key, args.rollback)
        return

    excel_resolved = cari_file_excel(args.excel)
    if excel_resolved:
        raw_cat = ekstrak_raw_dari_xlsx(excel_resolved)
        label_sumber = excel_resolved
    else:
        raw_cat = json.loads(EMBEDDED_MASTER_CATALOG_JSON)
        label_sumber = "Katalog Tertanam DATA MASTER (1).xlsx"

    print("=" * 78)
    print("  DKB HPP & RESEP BATCH UPLOADER ->", args.api_url)
    print(f"  Mode Eksekusi : {'APPLY (TULIS KE DATABASE)' if args.apply else 'DRY-RUN (PRATINJAU READ-ONLY)'}")
    print(f"  Mode Harga    : {args.mode_harga} | Sumber: {label_sumber}")
    print("=" * 78)

    kamus = bangun_kamus_harga(raw_cat, mode_harga=args.mode_harga)
    print(f"[1/4] Kamus harga dimuat: {len(kamus['per_kode'])} entri kode bahan.")

    print("[2/4] Menarik daftar produk & resep dari database DKB...")
    semua_produk = tarik_semua_produk_koperasi(args.api_url, key)
    print(f"      Total baris koperasi.produk terbaca: {len(semua_produk)}")

    produk_by_id = {int(r["id"]): r for r in semua_produk}
    produk_by_toko_nama = {}
    harga_positif_per_nama = {}

    for r in semua_produk:
        tid = r.get("toko_id")
        nm_n = norm_teks(r.get("nama", ""))
        hb = float(r.get("hargabeli") or 0)
        if nm_n:
            produk_by_toko_nama[(tid, nm_n)] = r
            if hb > 0 and str(r.get("bahanbaku") or "").strip() in ("", "[]"):
                if nm_n not in harga_positif_per_nama:
                    harga_positif_per_nama[nm_n] = hb

    rencana_update = {}
    baris_preview_csv = []
    komponen_tak_dikenal = defaultdict(int)

    # Tahap A: Master Bahan Baku
    jml_bahan_master = 0
    for r in semua_produk:
        bb_raw = str(r.get("bahanbaku") or "").strip()
        if bb_raw not in ("", "[]") and bb_raw.startswith("["):
            continue
        pid = int(r["id"])
        hb_lama = float(r.get("hargabeli") or 0)
        brand = deteksi_brand_toko(r.get("toko_nama", ""))
        ent = cari_entri_excel(r.get("kode", ""), r.get("nama", ""), brand, kamus)

        hb_baru = None
        sumber = ""
        if ent and (hb_lama <= 0 or args.timpa_bahan):
            hb_baru = tentukan_harga_bahan_master(r, ent)
            sumber = f"MasterExcel:{ent['kode']}"
        elif hb_lama <= 0:
            nm_n = norm_teks(r.get("nama", ""))
            if nm_n in FALLBACK_RPA_AYAM:
                hb_baru = FALLBACK_RPA_AYAM[nm_n]
                sumber = "FallbackRPA"

        if hb_baru is not None and hb_baru > 0 and abs(hb_baru - hb_lama) > 0.005:
            r["hargabeli"] = hb_baru
            harga_positif_per_nama[norm_teks(r.get("nama", ""))] = hb_baru
            rencana_update[pid] = {"id": pid, "hargabeli": round(hb_baru, 2), "bahanbaku": None}
            jml_bahan_master += 1
            baris_preview_csv.append({
                "tipe_update": "MASTER_BAHAN",
                "produk_id": pid,
                "toko": r.get("toko_nama", ""),
                "kode": r.get("kode", ""),
                "nama_produk": r.get("nama", ""),
                "hpp_lama": hb_lama,
                "hpp_baru": round(hb_baru, 2),
                "rincian_resep": sumber,
            })

    # Tahap B: JSON Resep bahanbaku + Total HPP Produk Menu
    jml_resep_menu = 0
    jml_slot_komponen = 0
    for r in semua_produk:
        bb_raw = str(r.get("bahanbaku") or "").strip()
        if bb_raw in ("", "[]") or not bb_raw.startswith("["):
            continue
        try:
            arr_resep = json.loads(bb_raw)
        except Exception:
            continue
        if not isinstance(arr_resep, list) or not arr_resep:
            continue

        pid = int(r["id"])
        tid = r.get("toko_id")
        brand = deteksi_brand_toko(r.get("toko_nama", ""))
        hb_lama = float(r.get("hargabeli") or 0)
        hj_menu = float(r.get("hargajual") or 0)

        berubah_json = False
        total_hpp_resep = 0.0
        ringkasan_komp = []

        for komp in arr_resep:
            if not isinstance(komp, dict):
                continue
            id_b = komp.get("produkId") or komp.get("produk_id") or komp.get("produk")
            try:
                id_b_int = int(id_b) if id_b is not None else None
            except Exception:
                id_b_int = None

            nm_b = str(komp.get("nama") or "").strip()
            qty = float(komp.get("qty") or 0)
            harga_lama_k = float(komp.get("harga") or 0)

            row_bahan = produk_by_id.get(id_b_int) if id_b_int else None
            if row_bahan is None and nm_b:
                row_bahan = produk_by_toko_nama.get((tid, norm_teks(nm_b)))
                if row_bahan is not None and id_b_int is None:
                    id_b_int = int(row_bahan["id"])

            if id_b_int is not None:
                if komp.get("produk") != id_b_int or komp.get("produk_id") != id_b_int:
                    komp["produk"] = id_b_int
                    komp["produk_id"] = id_b_int
                    berubah_json = True

            if harga_lama_k > 0 and not args.timpa_bahan:
                harga_pakai = harga_lama_k
            else:
                harga_baru_k, _ = tentukan_harga_komponen_resep(
                    nm_b, qty, row_bahan, brand, kamus, harga_positif_per_nama
                )
                if harga_baru_k > 0:
                    harga_pakai = harga_baru_k
                    nilai_json = format_angka_resep(harga_pakai)
                    if komp.get("harga") != nilai_json:
                        komp["harga"] = nilai_json
                        berubah_json = True
                        jml_slot_komponen += 1
                else:
                    harga_pakai = harga_lama_k
                    komponen_tak_dikenal[nm_b or f"id:{id_b_int}"] += 1

            total_hpp_resep += qty * harga_pakai
            ringkasan_komp.append(f"{nm_b}:{qty}x{format_angka_resep(harga_pakai)}")

        hpp_bulat = round(total_hpp_resep, 2)
        if hj_menu > 0 and hpp_bulat > hj_menu * 10.0:
            print(f"  [LEWATI >10x HARGA JUAL] id={pid} {r.get('nama')} (HPP={hpp_bulat} vs Jual={hj_menu})")
            continue

        target_hb = hpp_bulat if hpp_bulat > 0 else hb_lama
        if berubah_json or (hpp_bulat > 0 and abs(hpp_bulat - hb_lama) >= 1.0):
            rencana_update[pid] = {
                "id": pid,
                "hargabeli": target_hb,
                "bahanbaku": json.dumps(arr_resep, ensure_ascii=False, separators=(",", ":")),
            }
            jml_resep_menu += 1
            baris_preview_csv.append({
                "tipe_update": "RESEP_MENU",
                "produk_id": pid,
                "toko": r.get("toko_nama", ""),
                "kode": r.get("kode", ""),
                "nama_produk": r.get("nama", ""),
                "hpp_lama": hb_lama,
                "hpp_baru": target_hb,
                "rincian_resep": " | ".join(ringkasan_komp),
            })

    cap = datetime.datetime.now().strftime("%Y%m%d_%H%M%S")
    preview_csv = f"preview_batch_hpp_dkb_{cap}.csv"
    with open(preview_csv, "w", newline="", encoding="utf-8-sig") as fcsv:
        writer = csv.DictWriter(
            fcsv,
            fieldnames=["tipe_update", "produk_id", "toko", "kode", "nama_produk", "hpp_lama", "hpp_baru", "rincian_resep"],
        )
        writer.writeheader()
        writer.writerows(baris_preview_csv)

    print("\n[3/4] Ringkasan Rencana Pembaruan:")
    print(f"      - Master Bahan Baku           : {jml_bahan_master} baris")
    print(f"      - Produk Menu Ber-Resep       : {jml_resep_menu} produk ({jml_slot_komponen} slot HPP Satuan diisi)")
    print(f"      - Total baris koperasi.produk : {len(rencana_update)} baris")
    print(f"      - Laporan pratinjau CSV       : {preview_csv}")

    if komponen_tak_dikenal:
        print("      - Komponen belum terpetakan di Excel/DB:")
        for k_miss, cnt in sorted(komponen_tak_dikenal.items(), key=lambda x: -x[1])[:15]:
            print(f"          * {k_miss} ({cnt}x)")

    if not args.apply:
        sinkron_schema_tenant(args.api_url, key, kamus, apply_write=False, timpa_bahan=args.timpa_bahan)
        print("\n[4/4] Mode DRY-RUN selesai (tidak ada perubahan ditulis ke database).")
        print("      Tambahkan flag --apply untuk mengunggah perubahan ke https://dkb.ebisnis.id/dkb/Api.")
        return

    backup_json = f"backup_hpp_dkb_sebelum_update_{cap}.json"
    backup_rows = [
        {
            "id": int(produk_by_id[pid]["id"]),
            "hargabeli": produk_by_id[pid].get("hargabeli"),
            "bahanbaku": produk_by_id[pid].get("bahanbaku"),
        }
        for pid in sorted(rencana_update.keys())
    ]
    with open(backup_json, "w", encoding="utf-8") as fb:
        json.dump(backup_rows, fb, ensure_ascii=False, indent=2)

    print(f"\n[4/4] Cadangan rollback tersimpan di: {backup_json}")
    updated_kop = eksekusi_batch_update_koperasi(args.api_url, key, list(rencana_update.values()), ukuran_batch=200)
    updated_ten = sinkron_schema_tenant(args.api_url, key, kamus, apply_write=True, timpa_bahan=args.timpa_bahan)

    print("=" * 78)
    print(f"  SELESAI! koperasi.produk: {updated_kop} baris | schema tenant: {updated_ten} baris.")
    print("  Buka Master Data -> Produk di aplikasi dkb lalu klik 'Sinkron Produk'.")
    print("=" * 78)


if __name__ == "__main__":
    main()
