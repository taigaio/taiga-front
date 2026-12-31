###
# This source code is licensed under the terms of the
# GNU Affero General Public License found in the LICENSE file in
# the root directory of this source tree.
#
# Copyright (c) 2021-present Kaleidos INC
###

taiga = @.taiga
debounce = @.taiga.debounce

module = angular.module("taigaAuth", ["taigaResources"])

emailVerificationRequired = (response) ->
    data = response?.data
    return data?.status == "email_verification_required" or
           data?.code == "email_verification_required"

loginEmail = (data) ->
    return unless data?.type == "normal" and typeof data.username == "string"
    email = data.username.trim()
    return email if /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)

class LoginPage
    @.$inject = [
        'tgCurrentUserService',
        '$location',
        '$tgNavUrls',
        '$routeParams',
        '$tgAuth'
    ]

    constructor: (currentUserService, $location, $navUrls, $routeParams, $auth) ->
        if currentUserService.isAuthenticated()
            if not $routeParams['force_login']
                url = $navUrls.resolve("home")
                if $routeParams['next']
                    url = decodeURIComponent($routeParams['next'])
                    $location.search('next', null)

                if $routeParams['unauthorized']
                    $auth.clear()
                    $auth.removeToken()
                else
                    $location.url(url)


module.controller('LoginPage', LoginPage)

#############################################################################
## Authentication Service
#############################################################################

class AuthService extends taiga.Service
    @.$inject = ["$rootScope",
                 "$tgStorage",
                 "$tgModel",
                 "$tgResources",
                 "$tgHttp",
                 "$tgUrls",
                 "$tgConfig",
                 "$tgUserPilot",
                 "$translate",
                 "tgCurrentUserService",
                 "tgThemeService",
                 "$tgAnalytics",
                 "$q"]

    constructor: (@rootscope, @storage, @model, @rs, @http, @urls, @config, @userpilot, @translate, @currentUserService,
                  @themeService, @analytics, @q) ->
        super()

        userModel = @.getUser()
        @._currentTheme = @._getUserTheme()

        @.setUserdata(userModel)

    setUserdata: (userModel) ->
        if userModel
            @.userData = Immutable.fromJS(userModel.getAttrs())
            @currentUserService.setUser(@.userData)
        else
            @.userData = null
        @analytics.setUserId()

    _getUserTheme: ->
        compiledThemes = window._taigaAvailableThemes
        defaultTheme = @config.get("defaultTheme") || "taiga"

        if !_.includes(@config.get("themes"), @rootscope.user?.theme) || !compiledThemes.includes(@rootscope.user?.theme)
            return defaultTheme

        return @rootscope.user?.theme

    _setTheme: ->
        newTheme = @._getUserTheme()

        if @._currentTheme != newTheme
            @._currentTheme = newTheme
            @themeService.use(@._currentTheme)

    _setLocales: ->
        lang = @rootscope.user?.lang || @config.get("defaultLanguage") || "en"
        @translate.preferredLanguage(lang)  # Needed for calls to the api in the correct language
        @translate.use(lang)                # Needed for change the interface in runtime

    getUser: ->
        if @rootscope.user
            return @rootscope.user

        userData = @storage.get("userInfo")

        if userData
            user = @model.make_model("users", userData)
            @rootscope.user = user
            @._setLocales()

            @._setTheme()

            return user
        else
            @._setTheme()

        return null

    setUser: (user) ->
        @pendingInvitationToken = null
        @pendingVerificationEmail = null
        @rootscope.auth = user
        @storage.set("userInfo", user.getAttrs())
        @rootscope.user = user

        @.setUserdata(user)

        @._setLocales()
        @._setTheme()

    clear: ->
        @rootscope.auth = null
        @rootscope.user = null
        @storage.remove("userInfo")

    setRefreshToken: (token) ->
        @storage.set("refresh", token)

    getRefreshToken: ->
        return @storage.get("refresh")

    setToken: (token) ->
        @storage.set("token", token)

    getToken: ->
        return @storage.get("token")

    removeToken: ->
        @storage.remove("token")
        @storage.remove("refresh")

    isAuthenticated: ->
        if @.getUser() != null
            return true
        return false

    isEmailVerificationRequired: (response) ->
        return emailVerificationRequired(response)

    ## Http interface
    refresh: () ->
        url = @urls.resolve("user-me")

        return @http.get(url).then (data, status) =>
            user = data.data
            user.token = @.getUser().auth_token

            user = @model.make_model("users", user)

            @.setUser(user)
            @rootscope.$broadcast("auth:refresh", user)
            return user

    login: (data, type) ->
        url = @urls.resolve("auth")

        data = _.clone(data, false)
        data.type = if type then type else "normal"

        @.removeToken()

        return @http.post(url, data).then (response) =>
            if emailVerificationRequired(response)
                @rootscope.$broadcast("auth:verification-required", data.invitation_token, loginEmail(data))
                return @q.reject(response)

            user = @model.make_model("users", response.data)
            @.setToken(user.auth_token)
            @.setRefreshToken(user.refresh)
            @.setUser(user)
            @rootscope.$broadcast("auth:login", user)
            return user

    logout: ->
        @pendingInvitationToken = null
        @pendingVerificationEmail = null
        @.removeToken()
        @.clear()
        @currentUserService.removeUser()

        @._setTheme()
        @._setLocales()
        @rootscope.$broadcast("auth:logout")
        @analytics.setUserId()

    register: (data, type, existing) ->
        url = @urls.resolve("auth-register")

        data = _.clone(data, false)
        data.type = if type then type else "public"
        if type == "private"
            data.existing = if existing then existing else false

        @.removeToken()

        return @http.post(url, data).then (response) =>
            if emailVerificationRequired(response)
                @rootscope.$broadcast("auth:verification-required", null, data.email)
                return @q.reject(response)

            user = @model.make_model("users", response.data)
            @.setToken(user.auth_token)
            @.setUser(user)
            @rootscope.$broadcast("auth:register", user)
            return user

    getInvitation: (token) ->
        return @rs.invitations.get(token)

    acceptInvitiationWithNewUser: (data) ->
        return @.register(data, "private", false)

    forgotPassword: (data) ->
        url = @urls.resolve("users-password-recovery")
        data = _.clone(data, false)
        @.removeToken()
        return @http.post(url, data)

    changePasswordFromRecovery: (data) ->
        url = @urls.resolve("users-change-password-from-recovery")
        data = _.clone(data, false)
        @.removeToken()
        return @http.post(url, data)

    changeEmail: (data, options) ->
        url = @urls.resolve("users-change-email")
        data = _.clone(data, false)
        return @http.post(url, data, null, options)

    resendRegistration: (data) ->
        url = @urls.resolve("auth-resend-registration")
        data = _.clone(data, false)
        return @http.post(url, data, null, {handleNetworkErrorLocally: true})

    cancelAccount: (data) ->
        url = @urls.resolve("users-cancel-account")
        data = _.clone(data, false)
        return @http.post(url, data)

    exportProfile: () ->
        url = @urls.resolve("users-export")
        return @http.post(url)

    sendVerificationEmail: () ->
        url = @urls.resolve("user-send-verification-email")
        return @http.post(url)

module.service("$tgAuth", AuthService)


#############################################################################
## Auth HTTP interceptor
#############################################################################

AuthHttpIntercept = (
    $q, $location, $navUrls, $lightboxService, errorHandlingService,
    $injector, urls, storage, $rootScope
) ->
    retry = {
        inProgress: false,
        promise: null
    }

    redirectToEmailVerification = (invitationToken, email) ->
        target = "/" + _.trimStart($navUrls.resolve("verify-email"), "/")
        auth = $injector.get('$tgAuth')
        authenticated = auth.isAuthenticated()
        if $location.path() == target and !authenticated
            return

        auth.logout() if authenticated
        auth.pendingInvitationToken = invitationToken
        auth.pendingVerificationEmail = email
        if email
            stopListening = $rootScope.$on "$locationChangeStart", (event) ->
                stopListening()
                # Wait until all navigation guards have run.
                $rootScope.$evalAsync ->
                    if event.defaultPrevented or $location.path() != target
                        auth.pendingVerificationEmail = null

        # Taiga cancels navigation while a lightbox is open.
        $lightboxService.closeAll()
        $location.url(target)

    $rootScope.$on "auth:verification-required", (event, invitationToken, email) ->
        redirectToEmailVerification(invitationToken, email)

    httpResponseError = (response) ->
        url = response.config?.url || ""

        if emailVerificationRequired(response)
            login = response.config.data if url == urls.resolve("auth")
            redirectToEmailVerification(login?.invitation_token, loginEmail(login))
            return $q.reject(response)

        if url == urls.resolve("refresh")
            return $q.reject(response)

        if response.status == 0 || (response.status == -1 && !response.config?.cancelable)
            # Keep the public verification forms visible so the user can retry.
            unless response.config?.handleNetworkErrorLocally
                $lightboxService.closeAll()
                errorHandlingService.error()
        else if response.status == 401 and $location.url().indexOf('/login') == -1
            return new Promise (resolve, reject) =>
                $http = $injector.get('$http')

                removeUser = () =>
                    storage.remove("token")
                    storage.remove("userInfo")

                refreshTokenReponse = (responseRefresh) =>
                    storage.set("token", responseRefresh.data.auth_token)
                    storage.set("refresh", responseRefresh.data.refresh)

                    response.config.headers.Authorization = "Bearer #{responseRefresh.data.auth_token}"
                    return $http(response.config).then (result) =>
                        resolve(result)

                errorToken = () =>
                    nextUrl = $location.url()
                    search = $location.search()
                    storage.remove("refresh")
                    removeUser()

                    if search.force_next
                        window.location.href = $navUrls.resolve("login") + '?force_next=' +  search.force_next
                    else
                        window.location.href = $navUrls.resolve("login") + '?unauthorized=true&next=' + nextUrl

                if retry.inProgress
                    retry.promise
                        .then (responseRefresh) =>
                            return refreshTokenReponse(responseRefresh)
                            .catch (err) =>
                                # original request error
                                reject(err)
                        .catch (err) =>
                            # refresh token error
                            if emailVerificationRequired(err)
                                reject(err)
                                return
                            errorToken()
                            reject(err)
                else
                    retry.inProgress = true

                    apiUrl = urls.resolve('refresh')
                    refreshToken = storage.get("refresh")

                    if refreshToken
                        request = $http.post(apiUrl, {refresh: refreshToken})
                        retry.promise = request

                        request.then (responseRefresh) =>
                            retry.inProgress = false
                            return refreshTokenReponse(responseRefresh)
                            .catch (err) =>
                                # original request error
                                reject(err)

                        request.catch (err) =>
                            retry.inProgress = false
                            if emailVerificationRequired(err)
                                reject(err)
                                return
                            # refresh token error
                            errorToken()
                            reject(err)

                    else
                        window.location.href = $navUrls.resolve("login") + '?force_login'

                        nextUrl = $location.url()
                        search = $location.search()
                        removeUser()

                        if search.force_next
                            window.location.href = $navUrls.resolve("login") + '?force_next=' +  search.force_next
                        else
                            window.location.href = $navUrls.resolve("login") + '?unauthorized=true&next=' + nextUrl

                        reject(response)

                        return
        return $q.reject(response)

    return {
        responseError: httpResponseError
    }

module.factory("authHttpIntercept", ["$q", "$location", "$tgNavUrls", "lightboxService",
                                     "tgErrorHandlingService", "$injector", "$tgUrls", "$tgStorage",
                                     "$rootScope", AuthHttpIntercept])


#############################################################################
## Login Directive
#############################################################################

# Directive that manages the visualization of public register
# message/link on login page.

PublicRegisterMessageDirective = ($config, $navUrls, $routeParams, templates) ->
    template = templates.get("auth/login-text.html", true)

    templateFn = ->
        publicRegisterEnabled = $config.get("publicRegisterEnabled")
        if not publicRegisterEnabled
            return ""

        url = $navUrls.resolve("register")

        if $routeParams['force_next']
            nextUrl = encodeURIComponent($routeParams['force_next'])
            url += "?next=#{nextUrl}"

        return template({url:url})

    return {
        restrict: "AE"
        scope: {}
        template: templateFn
    }

module.directive("tgPublicRegisterMessage", ["$tgConfig", "$tgNavUrls", "$routeParams",
                                             "$tgTemplate", PublicRegisterMessageDirective])


LoginDirective = ($auth, $confirm, $location, $config, $routeParams, $navUrls, $events, $translate, $window, $analytics) ->
    link = ($scope, $el, $attrs) ->
        form = new checksley.Form($el.find("form.login-form"))
        $scope.defaultLoginEnabled = $config.get("defaultLoginEnabled", true)

        # ignore next param if is the login or discover page
        if $routeParams['next'] and $routeParams['next']  != $navUrls.resolve("login") and !$routeParams['next'].startsWith("%2Fdiscover")
            $scope.nextUrl = decodeURIComponent($routeParams['next'])
        else
            $scope.nextUrl = $navUrls.resolve("home")

        if $routeParams['force_next']
            $scope.nextUrl = decodeURIComponent($routeParams['force_next'])

        onSuccess = (response) ->
            $events.setupConnection()
            $analytics.trackEvent("auth", "login", "user login", 1)

            if $scope.nextUrl.indexOf('http') == 0
                $window.location.href = $scope.nextUrl
            else
                $location.url($scope.nextUrl)

        onError = (response) ->
            return if $auth.isEmailVerificationRequired(response)

            $confirm.notify("light-error", $translate.instant("LOGIN_FORM.ERROR_AUTH_INCORRECT"))

        $scope.onKeyUp = (event) ->
            target = angular.element(event.currentTarget)
            value = target.val()
            $scope.iscapsLockActivated = false
            if value != value.toLowerCase()
                $scope.iscapsLockActivated = true

        submit = debounce 2000, (event) =>
            event.preventDefault()

            if not form.validate()
                return

            data = {
                "username": $el.find("form.login-form input[name=username]").val(),
                "password": $el.find("form.login-form input[name=password]").val()
            }

            loginFormType = $config.get("loginFormType", "normal")

            promise = $auth.login(data, loginFormType)
            return promise.then(onSuccess, onError)

        $el.on "submit", "form", submit

        window.prerenderReady = true

        $scope.$on "$destroy", ->
            $el.off()

    return {link:link}

module.directive("tgLogin", ["$tgAuth", "$tgConfirm", "$tgLocation", "$tgConfig", "$routeParams",
                             "$tgNavUrls", "$tgEvents", "$translate", "$window", "$tgAnalytics", LoginDirective])


#############################################################################
## Register Directive
#############################################################################

RegisterDirective = ($auth, $confirm, $location, $navUrls, $config, $routeParams, $analytics, $translate, $window) ->
    link = ($scope, $el, $attrs) ->
        if not $config.get("publicRegisterEnabled")
            $location.path($navUrls.resolve("not-found"))
            $location.replace()

        $scope.data = {}
        form = $el.find("form").checksley({onlyOneErrorElement: true})

        if $routeParams['next'] and $routeParams['next'] != $navUrls.resolve("login")
            $scope.nextUrl = decodeURIComponent($routeParams['next'])
        else
            $scope.nextUrl = $navUrls.resolve("home")

        onSuccessSubmit = (response) ->
            $analytics.trackEvent("auth", "register", "user registration", 1)

            if $scope.nextUrl.indexOf('http') == 0
                $window.location.href = $scope.nextUrl
            else
                $location.url($scope.nextUrl)

        onErrorSubmit = (response) ->
            return if $auth.isEmailVerificationRequired(response)

            if response.data._error_message
                text = $translate.instant("COMMON.GENERIC_ERROR", {error: response.data._error_message})
                $confirm.notify("light-error", text)

            form.setErrors(response.data)

        submit = debounce 2000, (event) =>
            event.preventDefault()

            if not form.validate()
                return

            promise = $auth.register($scope.data)
            promise.then(onSuccessSubmit, onErrorSubmit)

        $el.on "submit", "form", submit

        $scope.$on "$destroy", ->
            $el.off()

        window.prerenderReady = true

    return {link:link}

module.directive("tgRegister", ["$tgAuth", "$tgConfirm", "$tgLocation", "$tgNavUrls", "$tgConfig",
                                "$routeParams", "$tgAnalytics", "$translate", "$window", RegisterDirective])


#############################################################################
## Register Options Directive
#############################################################################

RegisterOptionsDirective = () ->
    return { }

module.directive("tgRegisterOptions", [RegisterOptionsDirective])


#############################################################################
## Forgot Password Directive
#############################################################################

ForgotPasswordDirective = ($auth, $confirm, $location, $navUrls, $translate) ->
    link = ($scope, $el, $attrs) ->
        $scope.data = {}
        form = $el.find("form").checksley()

        onSuccessSubmit = (response) ->
            $location.path($navUrls.resolve("login"))

            title = $translate.instant("FORGOT_PASSWORD_FORM.SUCCESS_TITLE")
            message = $translate.instant("FORGOT_PASSWORD_FORM.SUCCESS_TEXT")

            $confirm.success(title, message)

        onErrorSubmit = (response) ->
            text = $translate.instant("FORGOT_PASSWORD_FORM.ERROR")

            $confirm.notify("light-error", text)

        submit = debounce 2000, (event) =>
            event.preventDefault()

            if not form.validate()
                return

            promise = $auth.forgotPassword($scope.data)
            promise.then(onSuccessSubmit, onErrorSubmit)

        $el.on "submit", "form", submit

        $scope.$on "$destroy", ->
            $el.off()

        window.prerenderReady = true

    return {link:link}

module.directive("tgForgotPassword", ["$tgAuth", "$tgConfirm", "$tgLocation", "$tgNavUrls", "$translate",
                                      ForgotPasswordDirective])


#############################################################################
## Change Password from Recovery Directive
#############################################################################

ChangePasswordFromRecoveryDirective = ($auth, $confirm, $location, $params, $navUrls, $translate) ->
    link = ($scope, $el, $attrs) ->
        $scope.data = {}

        if $params.token?
            $scope.tokenInParams = true
            $scope.data.token = $params.token
        else
            $location.path($navUrls.resolve("login"))

            text = ''
            text = response.data.token.map((message) ->
                return "#{text} #{message}"
            )
            $confirm.notify("light-error", text)

        form = $el.find("form").checksley()

        onSuccessSubmit = (response) ->
            $location.path($navUrls.resolve("login"))

            text = $translate.instant("CHANGE_PASSWORD_RECOVERY_FORM.SUCCESS")
            $confirm.success(text)

        onErrorSubmit = (response) ->
            text = ''
            text = response.data.password.map((message) ->
                return "#{text} #{message}"
            )
            $confirm.notify("light-error", text)

        submit = debounce 2000, (event) =>
            event.preventDefault()

            if not form.validate()
                return

            promise = $auth.changePasswordFromRecovery($scope.data)
            promise.then(onSuccessSubmit, onErrorSubmit)

        $el.on "submit", "form", submit

        $scope.$on "$destroy", ->
            $el.off()

    return {link:link}

module.directive("tgChangePasswordFromRecovery", ["$tgAuth", "$tgConfirm", "$tgLocation", "$routeParams",
                                                  "$tgNavUrls", "$translate",
                                                  ChangePasswordFromRecoveryDirective])


#############################################################################
## Invitation
#############################################################################

InvitationDirective = ($auth, $confirm, $location, $config, $params, $navUrls, $analytics, $translate, config) ->
    link = ($scope, $el, $attrs) ->
        token = $params.token

        promise = $auth.getInvitation(token)
        promise.then (invitation) ->
            $scope.invitation = invitation
            $scope.publicRegisterEnabled = config.get("publicRegisterEnabled")

        promise.then null, (response) ->
            $location.path($navUrls.resolve("login"))

            text = $translate.instant("INVITATION_LOGIN_FORM.NOT_FOUND")
            $confirm.notify("light-error", text)

        # Login form
        $scope.dataLogin = {token: token}
        loginForm = $el.find("form.login-form").checksley({onlyOneErrorElement: true})

        onSuccessSubmitLogin = (response) ->
            $analytics.trackEvent("auth", "invitationAccept", "invitation accept with existing user", 1)
            $location.path($navUrls.resolve("project", {project: $scope.invitation.project_slug}))
            text = $translate.instant("INVITATION_LOGIN_FORM.SUCCESS", {
                "project_name": $scope.invitation.project_name
            })

            $confirm.notify("success", text)

        onErrorSubmitLogin = (response) ->
            return if $auth.isEmailVerificationRequired(response)

            $confirm.notify("light-error", response.data._error_message)

        submitLogin = debounce 2000, (event) =>
            event.preventDefault()

            if not loginForm.validate()
                return

            loginFormType = $config.get("loginFormType", "normal")
            data = $scope.dataLogin

            promise = $auth.login({
                username: data.username,
                password: data.password,
                invitation_token: data.token
            }, loginFormType)
            promise.then(onSuccessSubmitLogin, onErrorSubmitLogin)

        $el.on "submit", "form.login-form", submitLogin
        $el.on "click", ".button-login", submitLogin

        # Register form
        $scope.dataRegister = {token: token}
        registerForm = $el.find("form.register-form").checksley({onlyOneErrorElement: true})

        onSuccessSubmitRegister = (response) ->
            $analytics.trackEvent("auth", "invitationAccept", "invitation accept with new user", 1)

            $location.path($navUrls.resolve("project", {project: $scope.invitation.project_slug}))
            text = $translate.instant("INVITATION_LOGIN_FORM.SUCCESS", {
                "project_name": $scope.invitation.project_name
            })
            $confirm.notify("success", text)

        onErrorSubmitRegister = (response) ->
            return if $auth.isEmailVerificationRequired(response)

            if response.data._error_message
                text = $translate.instant("COMMON.GENERIC_ERROR", {error: response.data._error_message})
                $confirm.notify("light-error", text)

            registerForm.setErrors(response.data)

        submitRegister = debounce 2000, (event) =>
            event.preventDefault()

            if not registerForm.validate()
                return

            promise = $auth.acceptInvitiationWithNewUser($scope.dataRegister)
            promise.then(onSuccessSubmitRegister, onErrorSubmitRegister)

        $el.on "submit", "form.register-form", submitRegister
        $el.on "click", ".button-register", submitRegister

        $scope.$on "$destroy", ->
            $el.off()

    return {link:link}

module.directive("tgInvitation", ["$tgAuth", "$tgConfirm", "$tgLocation", "$tgConfig", "$routeParams",
                                  "$tgNavUrls", "$tgAnalytics", "$translate", "$tgConfig", InvitationDirective])


#############################################################################
## Verify Email
#############################################################################

VerifyEmailDirective = ($repo, $auth, $confirm, $location, $params, $navUrls, $translate, $interval) ->
    getRetryAfter = (response, fallback) ->
        headers = response?.headers
        raw = null
        if typeof headers == "function"
            raw = headers("Retry-After") or headers("retry-after")
        else if headers?
            raw = headers["Retry-After"] or headers["retry-after"]

        seconds = parseInt(raw, 10)
        if isNaN(seconds) and raw
            date = Date.parse(raw)
            seconds = Math.ceil((date - Date.now()) / 1000) if not isNaN(date)
        if isNaN(seconds) or seconds < 0
            return fallback
        return seconds

    link = ($scope, $el, $attrs) ->
        $scope.pendingInvitationToken = $auth.pendingInvitationToken
        $scope.waitingForVerification = !$params.email_token
        # Hand off the address only to this wait view, never to a token link.
        $scope.pendingEmail = $auth.pendingVerificationEmail if $scope.waitingForVerification
        $auth.pendingVerificationEmail = null
        $scope.verificationSuccess = false
        $scope.verificationInvalid = false
        $scope.verificationRetryError = false
        $scope.submitting = false
        $scope.resend = {
            email: ""
            submitting: false
            accepted: false
            rateLimited: false
            connectionError: false
            waitSeconds: 0
        }
        $scope.data = {email_token: $params.email_token} if $params.email_token

        cooldownPromise = null
        tokenForm = $el.find("form.verify-email-token-form").checksley()
        resendForm = $el.find("form.resend-registration-form").checksley()

        startCooldown = (seconds) ->
            return if $scope.$$destroyed
            $interval.cancel(cooldownPromise) if cooldownPromise
            $scope.resend.waitSeconds = seconds
            if seconds == 0
                $scope.resend.rateLimited = false
                return

            cooldownPromise = $interval ->
                $scope.resend.waitSeconds -= 1
                if $scope.resend.waitSeconds == 0
                    $scope.resend.rateLimited = false
                    $scope.resend.accepted = false
                    cooldownPromise = null
            , 1000, seconds

        onSuccessSubmit = () ->
            $scope.submitting = false

            if $auth.isAuthenticated()
                $repo.queryOne("users", $auth.getUser().id).then (data) =>
                    $auth.setUser(data)
                $location.url($navUrls.resolve("home"))
                text = $translate.instant("VERIFY_EMAIL_FORM.SUCCESS")
                $confirm.success(text)
            else
                $scope.verificationSuccess = true

        onErrorSubmit = (response) ->
            $scope.submitting = false
            if response?.status == 400
                $scope.verificationInvalid = true
                $scope.verificationRetryError = false
            else
                $scope.verificationRetryError = true

        submit = ->
            return if $scope.waitingForVerification or $scope.submitting
            if not tokenForm.validate()
                return
            $scope.verificationRetryError = false
            $scope.submitting = true
            promise = $auth.changeEmail({email_token: $params.email_token}, {handleNetworkErrorLocally: true})
            promise.then(onSuccessSubmit, onErrorSubmit)

        onResendSuccess = (response) ->
            $scope.resend.submitting = false
            $scope.resend.connectionError = false
            $scope.resend.rateLimited = false
            $scope.resend.accepted = true
            startCooldown(60)

        onResendError = (response) ->
            $scope.resend.submitting = false
            $scope.resend.accepted = false
            if response?.status == 429
                $scope.resend.connectionError = false
                $scope.resend.rateLimited = true
                startCooldown(getRetryAfter(response, 60))
            else
                $scope.resend.rateLimited = false
                $scope.resend.connectionError = true
                startCooldown(0)

        $scope.requestResend = ->
            return if $scope.resend.submitting or $scope.resend.waitSeconds > 0
            return unless $scope.pendingEmail or resendForm.validate()
            $scope.resend.submitting = true
            $scope.resend.accepted = false
            $scope.resend.rateLimited = false
            $scope.resend.connectionError = false
            promise = $auth.resendRegistration({email: $scope.pendingEmail or $scope.resend.email})
            promise.then(onResendSuccess, onResendError)

        $el.on "submit", "form.verify-email-token-form", (event) ->
            event.preventDefault()
            submit()

        $el.on "click", "a.ng-submit-form", (event) ->
            event.preventDefault()
            submit()

        $el.on "submit", "form.resend-registration-form", (event) ->
            event.preventDefault()
            $scope.requestResend()

        $scope.$on "$destroy", ->
            $interval.cancel(cooldownPromise) if cooldownPromise
            $el.off()

    return {link:link}

module.directive("tgVerifyEmail", ["$tgRepo", "$tgAuth", "$tgConfirm", "$tgLocation",
                                   "$routeParams", "$tgNavUrls", "$translate", "$interval",
                                   VerifyEmailDirective])


#############################################################################
## Change Email
#############################################################################

ChangeEmailDirective = ($repo, $model, $auth, $confirm, $location, $params, $navUrls, $translate) ->
    link = ($scope, $el, $attrs) ->
        $scope.data = {}
        $scope.data.email_token = $params.email_token
        form = $el.find("form").checksley()

        onSuccessSubmit = (response) ->
            if $auth.isAuthenticated()
                $repo.queryOne("users", $auth.getUser().id).then (data) =>
                    $auth.setUser(data)
                $location.url($navUrls.resolve("home"))
            else
                $location.url($navUrls.resolve("login"))

            text = $translate.instant("CHANGE_EMAIL_FORM.SUCCESS")
            $confirm.success(text)

        onErrorSubmit = (response) ->
            return unless response.data
            text = $translate.instant("COMMON.GENERIC_ERROR", {error: response.data._error_message})

            $confirm.notify("light-error", text)

        submit = ->
            if not form.validate()
                return

            promise = $auth.changeEmail($scope.data)
            promise.then(onSuccessSubmit, onErrorSubmit)

        $el.on "submit", (event) ->
            event.preventDefault()
            submit()

        $el.on "click", "a.ng-submit-form", (event) ->
            event.preventDefault()
            submit()

        $scope.$on "$destroy", ->
            $el.off()

    return {link:link}

module.directive("tgChangeEmail", ["$tgRepo", "$tgModel", "$tgAuth", "$tgConfirm", "$tgLocation",
                                   "$routeParams", "$tgNavUrls", "$translate", ChangeEmailDirective])


#############################################################################
## Cancel account
#############################################################################

CancelAccountDirective = ($repo, $model, $auth, $confirm, $location, $params, $navUrls) ->
    link = ($scope, $el, $attrs) ->
        $scope.data = {}
        $scope.data.cancel_token = $params.cancel_token
        form = $el.find("form").checksley()

        onSuccessSubmit = (response) ->
            $auth.logout()
            $location.path($navUrls.resolve("home"))

            text = $translate.instant("CANCEL_ACCOUNT.SUCCESS")

            $confirm.success(text)

        onErrorSubmit = (response) ->
            text = $translate.instant("COMMON.GENERIC_ERROR", {error: response.data._error_message})

            $confirm.notify("error", text)

        submit = debounce 2000, (event) =>
            event.preventDefault()

            if not form.validate()
                return

            promise = $auth.cancelAccount($scope.data)
            promise.then(onSuccessSubmit, onErrorSubmit)

        $el.on "submit", "form", submit

        $scope.$on "$destroy", ->
            $el.off()

    return {link:link}

module.directive("tgCancelAccount", ["$tgRepo", "$tgModel", "$tgAuth", "$tgConfirm", "$tgLocation",
                                     "$routeParams","$tgNavUrls", CancelAccountDirective])
