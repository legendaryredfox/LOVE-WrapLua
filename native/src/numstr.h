/* Called by Lua (third_party/lua-5.1.5-psp.patch) in the single precision build. */
#ifndef NUMSTR_H
#define NUMSTR_H
void psp_num2str(char *s, float v);                          /* sprintf(s, "%.7g", v) */
int psp_fixed2str(char *s, const char *form, float v);       /* sprintf(s, form, v) when form is "%.Nf"; 0 when it has to be left to sprintf */
#endif
