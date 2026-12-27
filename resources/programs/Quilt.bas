10 rem quilt: a new patch every few seconds, with a tune made from the same numbers
20 rem written for macvic, for an unexpanded vic-20. change it! line 200 has the stitches
30 poke 36879,8: poke 36878,8: print "{clr}";
40 dim s(7),c(6),n(7)
50 for i=0 to 7: read s(i): next
60 for i=0 to 6: read c(i): next
70 for i=0 to 7: read n(i): next
80 a=int(rnd(1)*7)+1: b=int(rnd(1)*7)+1: d=int(rnd(1)*5)+2
90 for y=0 to 10: for x=0 to y
100 v=x*a+y*b+int(x*y/d): p=s(v and 7): q=c(v-int(v/7)*7)
110 u=x: w=y: gosub 300
120 if x<>y then u=y: w=x: gosub 300
130 poke 36876,n(v and 7): poke 36874,n(y and 7)
140 next: poke 36876,0: next
150 poke 36874,0: poke 36879,8+int(rnd(1)*6)+1
160 for t=1 to 1500: next: goto 80
200 data 160,102,95,105,81,90,83,86
210 data 1,7,3,5,4,2,6
220 data 195,201,207,215,219,225,228,231
300 rem the same stitch in all four corners
310 m=7680+22*w+u: e=30720
320 poke m,p: poke m+e,q
330 m=7680+22*w+21-u: poke m,p: poke m+e,q
340 m=7680+22*(21-w)+u: poke m,p: poke m+e,q
350 m=7680+22*(21-w)+21-u: poke m,p: poke m+e,q
360 return
