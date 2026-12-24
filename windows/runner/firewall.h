#ifndef RUNNER_FIREWALL_H_
#define RUNNER_FIREWALL_H_

#include <windows.h>

// İkisi de yavaştır; RunInBackground içinde çağrılır.

// Diğer cihazların bağlantıları, açık olan ağlarda bu programa ulaşabiliyor mu?
bool FirewallAllows();

// Yönetici onayı isteyip yerel ağa izin veren kuralı ekler. Kullanıcı
// onaylamazsa false döner.
bool AllowThroughFirewall(HWND owner);

#endif  // RUNNER_FIREWALL_H_
