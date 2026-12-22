# GroupFlow

เว็บแอปภาษาไทยสำหรับแบ่งงาน ติดตามกำหนดส่ง และบันทึกเวลาทำงานของสมาชิกในกลุ่ม ใช้ Supabase Anonymous Auth, Postgres, private Storage, Row Level Security และ Realtime

## ตั้งค่า Supabase

1. สร้าง Supabase project แล้วเปิด SQL Editor
2. รันไฟล์ `supabase/schema.sql` เพื่อสร้างตาราง, RLS, private Storage bucket, profile trigger และ RPC หากอัปเกรดจาก schema รุ่นก่อน ให้รันซ้ำหนึ่งครั้ง; งานเดิมที่เสร็จแล้วจะเป็น “ตรวจสอบผ่าน” งานที่เหลือจะเป็น “กำลังดำเนินการ” และโค้ดเชิญเก่าที่ไม่ใช่ 6 ตัว A–Z/0–9 จะถูกยกเลิก
3. ใน Authentication settings เปิด Anonymous Sign-Ins
4. คัดลอก `.env.example` เป็น `.env.local` แล้วกรอก Project URL และ publishable/anon key ห้ามใส่ `service_role` key ในแอปหรือ GitHub Pages

```sh
npm install
npm run dev
```

เมื่อเปิดแอปครั้งแรก ให้ใส่ชื่อแล้วเลือกสร้างโปรเจกต์กลุ่ม ระบบจะแสดงโค้ดเชิญสำหรับแชร์ให้เพื่อน สมาชิกใหม่ใส่ชื่อและโค้ดเดียวกันเพื่อเข้าร่วม งานและเวลาจะซิงก์ผ่าน Supabase Realtime ชื่อเป็นเพียงชื่อแสดงผล ไม่ใช่ข้อมูลยืนยันตัวตน; session ใช้ Supabase Anonymous Auth เพื่อบังคับใช้ RLS

ในรายละเอียดงาน สมาชิกส่งไฟล์หรือ Google Drive link ได้ โดยเก็บ submission ล่าสุดของแต่ละคนพร้อมผู้ส่ง/เวลา; ไฟล์เก็บใน private bucket และเปิดผ่าน signed URL สถานะงานมี 5 ขั้น: ยังไม่เริ่ม, กำลังดำเนินการ, ส่งงานแล้ว, ต้องแก้ไข และตรวจสอบผ่าน เฉพาะหัวหน้ากลุ่มอนุมัติหรือขอแก้ไขได้ พร้อม comments, แก้ไข/ลบงาน และการแจ้งเตือนในแอปเมื่อรับมอบหมาย มีงานใกล้กำหนด หรือมีการส่งงาน การแจ้งเตือนใกล้กำหนดจะถูกสร้างเมื่อสมาชิกเปิดแอป หลังรัน schema แล้วให้ทดสอบอัปโหลดไฟล์/Drive, เปลี่ยนสถานะ และ comments ใน task detail

## Deploy ด้วย GitHub Pages

1. สร้าง GitHub repository แล้ว push branch `main`
2. ตรวจว่า URL และ Supabase publishable key ใน `.github/workflows/deploy.yml` ตรงกับ project ของคุณ ค่านี้เป็น public client config ที่จะอยู่ใน JavaScript bundle อยู่แล้ว ห้ามใช้ `service_role` key
3. ใน repository settings เปิด Pages โดยเลือก source เป็น GitHub Actions
4. push เข้า `main` หรือสั่ง workflow `Deploy GroupFlow to GitHub Pages` จากแท็บ Actions

Workflow จะ build ด้วย Vite และ deploy โฟลเดอร์ `dist` โดยตั้ง base path ตามชื่อ repository ให้อัตโนมัติ

## ตรวจสอบก่อนใช้งานจริง

```sh
npm run build
npm run preview
```

ก่อนเปิดใช้งานจริง ให้ตรวจว่า Anonymous Sign-Ins เปิดอยู่และตั้งค่า RLS จาก `supabase/schema.sql` แล้ว อย่าใส่ `service_role` key ในแอป