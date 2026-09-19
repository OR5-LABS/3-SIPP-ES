static int fib(int n){return (n<2)?n:fib(n-1)+fib(n-2);}
static unsigned isqrt(unsigned x){unsigned r=0,odd=1,sum=1;while(sum<=x){r++;odd+=2;sum+=odd;}return r;}
int main(void){
  if(fib(15)!=610) return 3;
  int s=0; for(int i=1;i<=100;i++) s+=i; if(s!=5050) return 4;
  if(1234*5678!=7006652) return 5;
  if(1000000/7!=142857) return 6;
  if(1000000%7!=1) return 7;
  if((int)(-20)/3!=-6) return 8;
  int a[10]={9,3,7,1,8,2,6,0,5,4};
  for(int i=0;i<10;i++)for(int j=i+1;j<10;j++)if(a[j]<a[i]){int t=a[i];a[i]=a[j];a[j]=t;}
  for(int i=0;i<10;i++) if(a[i]!=i) return 20+i;
  if(isqrt(1000)!=31) return 9;
  return 1;
}
