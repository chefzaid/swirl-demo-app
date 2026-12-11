import { Component, ChangeDetectionStrategy, inject } from '@angular/core';
import { AuthService } from '../../services/auth.service';
import { RUNTIME_CONFIG } from '../../runtime-config';
import { toSignal } from '@angular/core/rxjs-interop';

@Component({
  selector: 'app-login',
  templateUrl: './login.component.html',
  changeDetection: ChangeDetectionStrategy.OnPush,
  styleUrls: ['./login.component.css']
})
export class LoginComponent {
  readonly readmeUrl = 'https://github.com/chefzaid/swirl-demo-app#readme';
  readonly authStatus = toSignal(this.authService.authStatus$, { initialValue: 'loading' });
  // Only show the disposable demo credentials for local development and the local Compose realm.
  private readonly runtimeConfig = inject(RUNTIME_CONFIG, { optional: true });
  readonly showDemoCredentials =
    this.runtimeConfig === null || this.runtimeConfig.keycloakRealm === 'swirl-demo-app';

  constructor(private readonly authService: AuthService) {}

  login() {
    this.authService.login();
  }
}
